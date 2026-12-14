import 'package:flutter/services.dart';
import 'package:petcare/features/settings/data/backup_crypto.dart';

/// 纯 Dart 测试用的假加密实现。
///
/// 2026-11-24 起 `.petcare` 包内数据也加密，且**没有密钥就整次备份失败**
/// （业主裁决：不落明文）。纯 `flutter test` 环境没有 Android Keystore，
/// 所以凡是「要造一份备份包」的测试都必须注入本类 —— 这不是放宽断言，
/// 是把「密钥从哪来」换成一个可控的桩；真实 AES-GCM 由真机用例
/// （`integration_test/device_verify_test.dart`）证明。
///
/// 变换是逐字节取反：能让「进包的是密文」与「能原样解回」都成立，
/// 又不需要任何平台通道。
class FakeBackupCrypto extends BackupCrypto {
  FakeBackupCrypto({this.available = true})
    : super(channel: const MethodChannel('test/fake_crypto'));

  /// 置 false 模拟「设备上没有可用密钥」，用于验证硬失败路径。
  bool available;

  int encryptCalls = 0;
  int decryptCalls = 0;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<Uint8List> encrypt(Uint8List plain) async {
    encryptCalls++;
    final Uint8List out = Uint8List(plain.length);
    for (int i = 0; i < plain.length; i++) {
      out[i] = 0xFF - plain[i];
    }
    return out;
  }

  @override
  Future<Uint8List> decrypt(Uint8List sealed) async {
    decryptCalls++;
    final Uint8List out = Uint8List(sealed.length);
    for (int i = 0; i < sealed.length; i++) {
      out[i] = 0xFF - sealed[i];
    }
    return out;
  }
}
