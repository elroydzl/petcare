import 'package:flutter/services.dart';

/// 备份加密的 Dart 侧（PRD v0.9 §4 P0-7、§10 A6；S13 换机恢复改造）。
///
/// 两代容器并存（格式由 Android 侧 `BackupCrypto.kt` 定死）：
///
/// - **v1（旧，只读）**：`MAGIC(8) || 1 || iv(12) || 密文+tag`，密钥只在
///   Android Keystore 里。卸载 App 会连带销毁 Keystore 条目，所以 v1 备份
///   **只在这台机器上能解** —— 这是 S13 的原始缺陷，现在不再产出 v1 包。
/// - **v2（唯一写入格式）**：`MAGIC(8) || 2 || iters(4) || slotCount(1) ||
///   slot[]{salt(16) || iv(12) || wrappedDEK(48)} || bodyIv(12) || 密文+tag`。
///   密钥由口令派生（PBKDF2-HMAC-SHA256，210000 次，16B salt，256-bit），
///   **不依赖 Keystore**，所以换机、卸载重装都能解。两个槽位装同一把随机
///   DEK：用户口令槽 + 写死的备用口令槽（[fallbackPassphrase] = `123`）。
///   任一口令都能解开同一份备份。
///
/// 「两个口令都能解」靠的是 DEK 双包裹而不是把数据加密两遍：标书主体只加密
/// 一份，DEK 各用每个口令派生的 key 包一层。改口令只影响新包的槽位，旧包用
/// 旧口令或 123 都还能开。
///
/// 安全边界（与设置页文案一致）：写死的 123 随应用代码发布，任何人拿到备份
/// 文件都能用 123 解开；用户口令只防「拿到备份但不知道 123」的人，不防知道
/// 123 的人。
///
/// 平台不支持（纯 Dart 测试、iOS、桌面）时 [isAvailable] 返回 false —— 调用方
/// 必须**跳过加密条目**或整次失败，绝不允许退回明文落盘。
class BackupCrypto {
  BackupCrypto({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'petcare/backup_crypto';

  /// 写死在代码里的备用口令（业主裁定，2026-11-27）。
  ///
  /// 作用只有一个：用户忘了自己设的口令时还能把备份拿回来。它同时意味着
  /// 「拿到备份文件的人都知道 123」，所以它不提供任何机密性 —— 机密性来自
  /// 用户口令这道「不知情屏障」，而这道屏障对知道 123 的人无效。
  static const String fallbackPassphrase = '123';

  /// KDF 口径：PBKDF2-HMAC-SHA256，210000 次迭代，256-bit key。写在这里只为
  /// 让 manifest 与测试能引用同一个数；真正的派生在 Android 侧完成。
  static const int kdfIterations = 210000;

  /// 密文魔数（与 `BackupCrypto.kt` 的 `MAGIC` 逐字节一致）。
  ///
  /// 导入侧靠它区分「新格式密文」与「旧版明文 JSON」—— 不新增文件类型，
  /// 两种导出文件走同一个导入入口。
  static const List<int> magic = <int>[
    0x50, 0x45, 0x54, 0x43, 0x53, 0x56, 0x42, 0x4B, // "PETCSVBK"
  ];

  /// v2 容器里版本字节的下标。
  static const int _versionIndex = 8;

  /// 这段字节是不是本通道产出的密文（只看头，不解密）。
  static bool looksSealed(List<int> bytes) {
    if (bytes.length < magic.length) return false;
    for (int i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }

  /// 密文版本号；不是密文返回 null。
  static int? sealedVersion(List<int> bytes) {
    if (!looksSealed(bytes) || bytes.length <= _versionIndex) return null;
    return bytes[_versionIndex];
  }

  /// 是不是「口令双槽」的新格式（v2）。
  static bool looksSealedV2(List<int> bytes) => sealedVersion(bytes) == 2;

  final MethodChannel _channel;

  /// 候选口令表（顺序即尝试顺序）。由 [BackupService] 在每次加密/解密前设好：
  /// - 加密时它同时是「要写几个槽位」（去重后，通常 1–2 个）；
  /// - 解密时它是「依次去开的候选」（显式输入 → 本机已存 → 写死的 123）。
  ///
  /// 放在对象上而不是每次调用传参：既有测试里大量子类只覆写
  /// `encrypt/decrypt`，改签名会把它们全部打红，而这里本来就只有一个调用方。
  List<String> passphrases = const <String>[];

  bool? _availableCache;

  /// 这台设备能不能加密。结果缓存：通道只在 App 生命周期内存在。
  Future<bool> isAvailable() async {
    final bool? cached = _availableCache;
    if (cached != null) return cached;
    try {
      final bool? ok = await _channel.invokeMethod<bool>('available');
      return _availableCache = ok ?? false;
    } catch (_) {
      // 三种失败都当「不可用」：平台没有这个通道（MissingPluginException）、
      // 通道报错（PlatformException）、以及纯 Dart 测试里根本没初始化
      // ServicesBinding（那是 FlutterError，不是 Exception）。
      // 这里只是在探测能力，任何失败都不该把备份流程带崩 —— 更不允许
      // 失败后退回明文落盘。
      return _availableCache = false;
    }
  }

  List<String> _clean(List<String> source) {
    final List<String> out = <String>[];
    for (final String raw in source) {
      final String value = raw.trim();
      if (value.isEmpty) continue;
      if (out.contains(value)) continue;
      out.add(value);
    }
    return out;
  }

  /// 加密一段字节。返回带头的完整密文（可直接写进备份包）。
  ///
  /// 口令表非空 → v2 双槽（换机可解）；为空 → v1（只在本机可解，仅测试或旧
  /// 调用方会走这条，产品流程不会）。
  Future<Uint8List> encrypt(Uint8List plain) async {
    final List<String> passes = _clean(passphrases);
    final Uint8List? out = passes.isEmpty
        ? await _channel.invokeMethod<Uint8List>(
            'encrypt',
            <String, Object?>{'bytes': plain},
          )
        : await _channel.invokeMethod<Uint8List>(
            'encrypt_v2',
            <String, Object?>{'bytes': plain, 'passphrases': passes},
          );
    if (out == null) throw StateError('加密返回空');
    return out;
  }

  /// 解密。v2 用 [passphrases] 里的候选逐个试；v1 走 Keystore（只读兼容）。
  ///
  /// 抛 [BackupPassphraseException] = 口令都对不上；
  /// 抛 [BackupLegacyKeyException] = 旧格式备份，钥匙不在这台机器上。
  Future<Uint8List> decrypt(Uint8List blob) async {
    final List<String> passes = _clean(passphrases);
    if (looksSealedV2(blob)) {
      if (passes.isEmpty) {
        throw BackupPassphraseException(const <String>[]);
      }
      try {
        final Uint8List? out = await _channel.invokeMethod<Uint8List>(
          'decrypt_any',
          <String, Object?>{'bytes': blob, 'passphrases': passes},
        );
        if (out == null) throw StateError('解密返回空');
        return out;
      } on PlatformException catch (e) {
        if (e.code == 'bad_passphrase') {
          throw BackupPassphraseException(passes);
        }
        rethrow;
      }
    }
    try {
      final Uint8List? out = await _channel.invokeMethod<Uint8List>(
        'decrypt',
        <String, Object?>{'bytes': blob},
      );
      if (out == null) throw StateError('解密返回空');
      return out;
    } on PlatformException catch (e) {
      if (e.code == 'decrypt') throw BackupLegacyKeyException(e.message);
      rethrow;
    }
  }
}

/// 口令都对不上（v2）。界面据此提示「用自己的口令，忘了就输 123」。
class BackupPassphraseException implements Exception {
  const BackupPassphraseException(this.tried);

  final List<String> tried;

  @override
  String toString() =>
      '这份备份用口令加密，现在这个口令解不开'
      '（已试 ${tried.length} 个口令）。忘了自己设的口令，就在恢复时输入 '
      '${BackupCrypto.fallbackPassphrase}。';
}

/// 旧格式（v1，Keystore）备份在这台机器上解不开 —— 钥匙在原来那台手机上，
/// 卸载或换机时已经随 Keystore 销毁。这是 S13 的历史包袱，只影响旧包。
class BackupLegacyKeyException implements Exception {
  const BackupLegacyKeyException(this.detail);

  final String? detail;

  @override
  String toString() =>
      '这份备份是旧版加密的，钥匙存在导出它的那台手机上，换机或重装后就解不开了。'
      '请在新做一份备份（用口令加密的那种）再换机。';
}
