package com.petcare.app

import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.SecureRandom
import java.util.concurrent.Executors
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/**
 * 备份加密的桥（PRD v0.9 §4 P0-7、§10 A6；S13 换机恢复改造）。
 *
 * 两代容器并存：
 *
 * **v1（旧，只读兼容）**：密钥只在 Android Keystore 里，Dart 侧永远拿不到。
 * 卸载 App 时系统删掉 Keystore 条目 → 历史 v1 备份永久不可解。这是 S13 的原始
 * 缺陷：设置页承诺「换机、换 App 都能用」，实现却是「只在这台机器上能解」。
 * 现在只留读取路径，不再产出 v1 包。
 * ```
 * MAGIC(8B) || version(1B=1) || iv(12B) || doFinal 输出(密文 + 16B GCM tag)
 * ```
 *
 * **v2（口令双槽，S13 起唯一写入格式）**：密钥由口令派生，**不依赖 Keystore**，
 * 所以换机、卸载重装都能解。两个槽位装同一把随机数据密钥（DEK）：
 * 用户口令槽 + 代码内写死的备用口令槽（`123`）。任一槽口令都能解开同一份备份：
 * - 用户忘了口令 → 输 123 照样恢复（这是产品明确要的兜底）；
 * - 用户改口令 → 只影响新包的槽位，旧包用旧口令或 123 都还能开。
 * ```
 * MAGIC(8B) || version(1B=2) || iters(4B BE) || slotCount(1B)
 *   || slot × slotCount: salt(16B) || iv(12B) || wrappedDEK(32B + 16B tag)
 *   || bodyIv(12B) || body(密文 + 16B tag)
 * ```
 * 派生：PBKDF2-HMAC-SHA256，210000 次迭代，16B 随机 salt → 256-bit key；
 * 载荷：AES-256-GCM（12B IV，tag 由 `doFinal` 内联，绝不另拼）。
 *
 * 安全边界（必须和 UI 文案一致）：写死的 123 随应用代码一起发布，任何人拿到
 * 备份文件都能用 123 解开；用户口令只防「拿到备份但不知道 123」的人，不防
 * 知道 123 的人。这条是业主裁定，不是实现疏漏。
 *
 * IV 必须取 `cipher.iv`（Keystore 路径）或自己随机生成并在头里带上（口令路径）：
 * `setRandomizedEncryptionRequired` 默认 true，手搓 IV 会抛
 * `InvalidAlgorithmParameterException`。
 */
object BackupCrypto {
    const val CHANNEL = "petcare/backup_crypto"

    private const val KEYSTORE = "AndroidKeyStore"
    private const val ALIAS = "petcare_backup_v1"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val TAG_BITS = 128
    private const val IV_BYTES = 12
    private const val TAG_BYTES = 16

    /** "PETCSVBK" —— 认出「这是 PetCare 的密文」，避免把任意文件当密文解。 */
    private val MAGIC = byteArrayOf(0x50, 0x45, 0x54, 0x43, 0x53, 0x56, 0x42, 0x4B)
    private const val FORMAT_V1: Byte = 1
    private const val FORMAT_V2: Byte = 2

    /** 前面的固定头长度（magic + version + iv），v1 用。 */
    private val HEADER_V1_BYTES = MAGIC.size + 1 + IV_BYTES

    // ---- v2 参数 ----
    private const val KDF_ALGORITHM = "PBKDF2WithHmacSHA256"
    private const val KDF_ITERATIONS = 210_000
    private const val SALT_BYTES = 16
    private const val KEY_BYTES = 32 // 256 bit
    private const val WRAPPED_BYTES = KEY_BYTES + TAG_BYTES // 48

    /** 口令都对不上时抛出；Dart 侧据此区分「口令错」与「包坏了」。 */
    class BadPassphraseException(message: String) : Exception(message)

    private val random = SecureRandom()

    private fun randomBytes(size: Int): ByteArray {
        val out = ByteArray(size)
        random.nextBytes(out)
        return out
    }

    private fun secretKey(): SecretKey {
        val keyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        val existing = keyStore.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry
        if (existing != null) return existing.secretKey

        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    // ---------------------------------------------------------------- v1 旧格式

    fun encrypt(plain: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        // 只给 key、不给 IV：平台自己生成，之后从 cipher.iv 取回来。
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val iv = cipher.iv
        require(iv.size == IV_BYTES) { "平台给的 IV 长度异常：${iv.size}" }
        val body = cipher.doFinal(plain) // 已含 16B tag
        val out = ByteArray(HEADER_V1_BYTES + body.size)
        System.arraycopy(MAGIC, 0, out, 0, MAGIC.size)
        out[MAGIC.size] = FORMAT_V1
        System.arraycopy(iv, 0, out, MAGIC.size + 1, iv.size)
        System.arraycopy(body, 0, out, HEADER_V1_BYTES, body.size)
        return out
    }

    fun decrypt(blob: ByteArray): ByteArray {
        require(blob.size >= HEADER_V1_BYTES + TAG_BYTES) { "密文长度不足，不是完整的备份块" }
        require(blob.copyOfRange(0, MAGIC.size).contentEquals(MAGIC)) {
            "魔数不匹配，这不是 PetCare 的密文"
        }
        val version = blob[MAGIC.size]
        require(version == FORMAT_V1) { "密文版本 $version 不支持" }
        val iv = blob.copyOfRange(MAGIC.size + 1, HEADER_V1_BYTES)
        val body = blob.copyOfRange(HEADER_V1_BYTES, blob.size)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(TAG_BITS, iv))
        return cipher.doFinal(body)
    }

    // ---------------------------------------------------------------- v2 口令双槽

    private fun deriveKey(passphrase: String, salt: ByteArray, iterations: Int): SecretKey {
        val spec = PBEKeySpec(passphrase.toCharArray(), salt, iterations, KEY_BYTES * 8)
        val factory = SecretKeyFactory.getInstance(KDF_ALGORITHM)
        val raw = factory.generateSecret(spec).encoded
        spec.clearPassword()
        return SecretKeySpec(raw, "AES")
    }

    private fun gcmSeal(key: SecretKey, iv: ByteArray, plain: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(TAG_BITS, iv))
        return cipher.doFinal(plain)
    }

    private fun gcmOpen(key: SecretKey, iv: ByteArray, body: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BITS, iv))
        return cipher.doFinal(body)
    }

    /**
     * 用 [passphrases] 里每个口令各包一层同一把随机 DEK，返回 v2 容器。
     *
     * 口令会被 trim，空串与重复项直接丢掉 —— 传空列表是调用方的 bug，直接拒绝：
     * 悄悄产出一个没人能解的包比失败更糟。
     */
    fun encryptWithPassphrases(plain: ByteArray, passphrases: List<String>): ByteArray {
        val slots: List<String> = passphrases
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
        require(slots.isNotEmpty()) { "至少需要一个口令才能加密备份" }

        val dek = randomBytes(KEY_BYTES)
        val dekKey = SecretKeySpec(dek, "AES")
        val bodyIv = randomBytes(IV_BYTES)
        val body = gcmSeal(dekKey, bodyIv, plain)

        val slotBytes = SALT_BYTES + IV_BYTES + WRAPPED_BYTES
        val out = ByteArray(
            MAGIC.size + 1 + 4 + 1 + slots.size * slotBytes + IV_BYTES + body.size,
        )
        var offset = 0
        System.arraycopy(MAGIC, 0, out, offset, MAGIC.size)
        offset += MAGIC.size
        out[offset] = FORMAT_V2
        offset += 1
        putInt(out, offset, KDF_ITERATIONS)
        offset += 4
        out[offset] = slots.size.toByte()
        offset += 1

        for (passphrase in slots) {
            val salt = randomBytes(SALT_BYTES)
            val iv = randomBytes(IV_BYTES)
            val wrapped = gcmSeal(deriveKey(passphrase, salt, KDF_ITERATIONS), iv, dek)
            require(wrapped.size == WRAPPED_BYTES) { "包出来的 DEK 长度异常：${wrapped.size}" }
            System.arraycopy(salt, 0, out, offset, SALT_BYTES)
            offset += SALT_BYTES
            System.arraycopy(iv, 0, out, offset, IV_BYTES)
            offset += IV_BYTES
            System.arraycopy(wrapped, 0, out, offset, WRAPPED_BYTES)
            offset += WRAPPED_BYTES
        }

        System.arraycopy(bodyIv, 0, out, offset, IV_BYTES)
        offset += IV_BYTES
        System.arraycopy(body, 0, out, offset, body.size)
        return out
    }

    /**
     * 用候选口令里的**任意一个**解开 v2 容器。
     *
     * 顺序由调用方给（Dart 侧：显式输入 → 本机存的口令 → 写死的 123），
     * 这里把「口令 × 槽位」全试一遍，全失败才抛 [BadPassphraseException]。
     * 试错成本 = 每次 PBKDF2 210000 次迭代，最坏 2 口令 × 2 槽。
     */
    fun decryptWithPassphrases(blob: ByteArray, passphrases: List<String>): ByteArray {
        require(blob.size >= MAGIC.size + 6 + IV_BYTES + TAG_BYTES) {
            "密文长度不足，不是完整的备份块"
        }
        require(blob.copyOfRange(0, MAGIC.size).contentEquals(MAGIC)) {
            "魔数不匹配，这不是 PetCare 的密文"
        }
        val version = blob[MAGIC.size]
        require(version == FORMAT_V2) { "密文版本 $version 不支持" }

        var offset = MAGIC.size + 1
        val iterations = readInt(blob, offset)
        offset += 4
        val slotCount = blob[offset].toInt() and 0xFF
        offset += 1
        require(iterations in 1..2_000_000) { "KDF 迭代次数异常：$iterations" }
        require(slotCount in 1..8) { "口令槽数量异常：$slotCount" }

        val slotBytes = SALT_BYTES + IV_BYTES + WRAPPED_BYTES
        require(blob.size >= offset + slotCount * slotBytes + IV_BYTES + TAG_BYTES) {
            "密文长度与槽数量不匹配"
        }

        data class Slot(val salt: ByteArray, val iv: ByteArray, val wrapped: ByteArray)

        val slots = ArrayList<Slot>(slotCount)
        repeat(slotCount) {
            val salt = blob.copyOfRange(offset, offset + SALT_BYTES)
            offset += SALT_BYTES
            val iv = blob.copyOfRange(offset, offset + IV_BYTES)
            offset += IV_BYTES
            val wrapped = blob.copyOfRange(offset, offset + WRAPPED_BYTES)
            offset += WRAPPED_BYTES
            slots.add(Slot(salt, iv, wrapped))
        }
        val bodyIv = blob.copyOfRange(offset, offset + IV_BYTES)
        offset += IV_BYTES
        val body = blob.copyOfRange(offset, blob.size)

        val candidates: List<String> = passphrases.map { it.trim() }.filter { it.isNotEmpty() }
        for (passphrase in candidates) {
            for (slot in slots) {
                val dek: ByteArray = try {
                    gcmOpen(deriveKey(passphrase, slot.salt, iterations), slot.iv, slot.wrapped)
                } catch (_: AEADBadTagException) {
                    continue // 这个口令开不了这个槽，试下一个
                } catch (_: GeneralSecurityException) {
                    continue
                }
                if (dek.size != KEY_BYTES) continue
                return try {
                    gcmOpen(SecretKeySpec(dek, "AES"), bodyIv, body)
                } catch (e: AEADBadTagException) {
                    throw BadPassphraseException("数据块校验失败：这份备份可能被改过")
                }
            }
        }
        throw BadPassphraseException("口令不对，解不开这份备份")
    }

    /** 按容器版本自动选路径：v2 走口令，v1 走 Keystore（只读兼容）。 */
    fun decryptAny(blob: ByteArray, passphrases: List<String>): ByteArray {
        require(blob.size > MAGIC.size) { "密文长度不足，不是完整的备份块" }
        require(blob.copyOfRange(0, MAGIC.size).contentEquals(MAGIC)) {
            "魔数不匹配，这不是 PetCare 的密文"
        }
        return when (val version = blob[MAGIC.size]) {
            FORMAT_V2 -> decryptWithPassphrases(blob, passphrases)
            FORMAT_V1 -> decrypt(blob)
            else -> throw IllegalArgumentException("密文版本 $version 不支持")
        }
    }

    private fun putInt(out: ByteArray, offset: Int, value: Int) {
        out[offset] = (value ushr 24).toByte()
        out[offset + 1] = (value ushr 16).toByte()
        out[offset + 2] = (value ushr 8).toByte()
        out[offset + 3] = value.toByte()
    }

    private fun readInt(blob: ByteArray, offset: Int): Int =
        ((blob[offset].toInt() and 0xFF) shl 24) or
            ((blob[offset + 1].toInt() and 0xFF) shl 16) or
            ((blob[offset + 2].toInt() and 0xFF) shl 8) or
            (blob[offset + 3].toInt() and 0xFF)

    private val mainHandler = Handler(Looper.getMainLooper())

    /**
     * PBKDF2 210,000 次迭代属于重 CPU 计算，必须在后台线程执行，
     * 防止连续加密 data.json + 几十张表 CSV 时阻塞 Android UI 主线程触发 ANR。
     */
    private val cryptoExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "petcare-backup-crypto").apply { isDaemon = true }
    }

    /** 把 MethodChannel 挂到引擎上。MainActivity.configureFlutterEngine 里调用。 */
    fun attach(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "available" -> result.success(true)
                    "encrypt" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes == null) {
                            result.error("bad_args", "bytes 缺失", null)
                            return@setMethodCallHandler
                        }
                        cryptoExecutor.execute {
                            try {
                                val out = encrypt(bytes)
                                mainHandler.post { result.success(out) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("encrypt", e.message, null) }
                            }
                        }
                    }
                    "decrypt" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes == null) {
                            result.error("bad_args", "bytes 缺失", null)
                            return@setMethodCallHandler
                        }
                        cryptoExecutor.execute {
                            try {
                                val out = decrypt(bytes)
                                mainHandler.post { result.success(out) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("decrypt", e.message, null) }
                            }
                        }
                    }
                    "encrypt_v2" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val passphrases = call.argument<List<String>>("passphrases")
                        if (bytes == null || passphrases == null) {
                            result.error("bad_args", "bytes 或 passphrases 缺失", null)
                            return@setMethodCallHandler
                        }
                        cryptoExecutor.execute {
                            try {
                                val out = encryptWithPassphrases(bytes, passphrases)
                                mainHandler.post { result.success(out) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("encrypt", e.message, null) }
                            }
                        }
                    }
                    "decrypt_any" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val passphrases = call.argument<List<String>>("passphrases")
                        if (bytes == null) {
                            result.error("bad_args", "bytes 缺失", null)
                            return@setMethodCallHandler
                        }
                        cryptoExecutor.execute {
                            try {
                                val out = decryptAny(bytes, passphrases ?: emptyList<String>())
                                mainHandler.post { result.success(out) }
                            } catch (e: BadPassphraseException) {
                                mainHandler.post { result.error("bad_passphrase", e.message, null) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("decrypt", e.message, null) }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
