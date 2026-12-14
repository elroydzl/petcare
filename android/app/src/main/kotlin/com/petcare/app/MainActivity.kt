package com.petcare.app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * SAF 导出/恢复的桥（ADR-009）。
 *
 * - 导出：ACTION_CREATE_DOCUMENT，用户选保存位置与文件名，成功回传 uri，
 *   Dart 侧把 ZIP 字节经 `writeToFile` 写进 openOutputStream。
 * - 恢复：ACTION_OPEN_DOCUMENT，用户选一个 .petcare 包，回传 uri，
 *   Dart 侧经 `readFromFile` 拿字节。
 *
 * 为什么不引 file_picker：只为两个 intent 引一个重依赖不值当；
 * 系统选择器（CREATE_DOCUMENT / OPEN_DOCUMENT）的返回就是 content:// uri，
 * ContentResolver 读写几十行搞定，零新依赖。
 */
class MainActivity : FlutterActivity() {
    private var pendingResult: MethodChannel.Result? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    companion object {
        const val CHANNEL = "petcare/saf"
        const val RC_CREATE = 7001
        const val RC_OPEN = 7002
        const val RC_PICK_DOCUMENT = 7003
        private val ioExecutor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "petcare-saf-io").apply { isDaemon = true }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // CSV 落盘加密（PRD §4 P0-7）：密钥在 Keystore，Dart 只经手字节。
        BackupCrypto.attach(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "createBackupFile" -> {
                        val suggestedName = call.argument<String>("suggestedName")
                            ?: "petcare-backup.petcare"
                        // SAF 只按 MIME 补后缀，EXTRA_TITLE 里的扩展名不算数：
                        // 一律 application/zip 会把报告存成 xxx.pdf.zip，
                        // 所以由 Dart 侧按内容传（PDF 传 application/pdf）。
                        val mime = call.argument<String>("mimeType") ?: "application/zip"
                        if (pendingResult != null) {
                            result.error("busy", "已有文件选择对话框在等待", null)
                            return@setMethodCallHandler
                        }
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = mime
                            putExtra(Intent.EXTRA_TITLE, suggestedName)
                        }
                        try {
                            startActivityForResult(intent, RC_CREATE)
                            pendingResult = result
                        } catch (e: Exception) {
                            result.error("unavailable", "此设备没有可用的文件选择器", null)
                        }
                    }
                    "pickBackupFile" -> {
                        if (pendingResult != null) {
                            result.error("busy", "已有文件选择对话框在等待", null)
                            return@setMethodCallHandler
                        }
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        try {
                            startActivityForResult(intent, RC_OPEN)
                            pendingResult = result
                        } catch (e: Exception) {
                            result.error("unavailable", "此设备没有可用的文件选择器", null)
                        }
                    }
                    "pickDocument" -> {
                        // 只收 PDF：导入的是化验单/出院小结，*/* 会把相册、
                        // 联系人导出这类完全不相干的东西也放进来。
                        val mime = call.argument<String>("mimeType") ?: "application/pdf"
                        // 第 7 步：一次选多份。选择器本身支持多选，只是
                        // 之前没开——分开点五次「导入 PDF」是纯粹的体力活。
                        val multiple = call.argument<Boolean>("multiple") ?: false
                        if (pendingResult != null) {
                            result.error("busy", "已有文件选择对话框在等待", null)
                            return@setMethodCallHandler
                        }
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = mime
                            // 有些机型把「文档」和「最近」分开，多给一份
                            // MIME 列表能提高选择器命中率。
                            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf(mime))
                            if (multiple) {
                                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                            }
                        }
                        try {
                            startActivityForResult(intent, RC_PICK_DOCUMENT)
                            pendingResult = result
                        } catch (e: Exception) {
                            result.error("unavailable", "此设备没有可用的文件选择器", null)
                        }
                    }
                    "writeToFile" -> {
                        val uriText = call.argument<String>("uri")
                        val bytes = call.argument<ByteArray>("bytes")
                        if (uriText == null || bytes == null) {
                            result.error("bad_args", "uri/bytes 缺失", null)
                            return@setMethodCallHandler
                        }
                        val resolver = applicationContext.contentResolver
                        ioExecutor.execute {
                            try {
                                resolver.openOutputStream(Uri.parse(uriText), "wt")?.use {
                                    it.write(bytes)
                                } ?: throw IllegalStateException("打不开输出流：$uriText")
                                mainHandler.post { result.success(null) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("io", e.message, null) }
                            }
                        }
                    }
                    "describeDocument" -> {
                        // 写完回查真实文件名：SAF 会按 MIME 补后缀，用户在
                        // 文件管理器里看到的可能和 EXTRA_TITLE 不一样。
                        val uriText = call.argument<String>("uri")
                        if (uriText == null) {
                            result.error("bad_args", "uri 缺失", null)
                            return@setMethodCallHandler
                        }
                        ioExecutor.execute {
                            try {
                                val meta = describeDocument(Uri.parse(uriText))
                                mainHandler.post { result.success(meta) }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("io", e.message, null) }
                            }
                        }
                    }
                    "readFromFile" -> {
                        val uriText = call.argument<String>("uri")
                        val maxBytes = call.argument<Int>("maxBytes")
                        if (uriText == null) {
                            result.error("bad_args", "uri 缺失", null)
                            return@setMethodCallHandler
                        }
                        val resolver = applicationContext.contentResolver
                        ioExecutor.execute {
                            try {
                                val uri = Uri.parse(uriText)
                                val bytes = resolver.openInputStream(uri)?.use { input ->
                                    if (maxBytes == null || maxBytes <= 0) {
                                        input.readBytes()
                                    } else {
                                        // 边读边数：网盘类提供者声称 3KB、实际
                                        // 300MB 时，先全读再判长度就是一次 OOM。
                                        val buffer = ByteArrayOutputStream()
                                        val chunk = ByteArray(64 * 1024)
                                        var total = 0
                                        while (true) {
                                            val n = input.read(chunk)
                                            if (n <= 0) break
                                            total += n
                                            if (total > maxBytes) {
                                                throw TooLargeException(maxBytes)
                                            }
                                            buffer.write(chunk, 0, n)
                                        }
                                        buffer.toByteArray()
                                    }
                                } ?: throw IllegalStateException("打不开输入流：$uriText")
                                mainHandler.post { result.success(bytes) }
                            } catch (e: TooLargeException) {
                                mainHandler.post {
                                    result.error("too_large", "文件超过 ${e.maxBytes} 字节", null)
                                }
                            } catch (e: Exception) {
                                mainHandler.post { result.error("io", e.message, null) }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val result = pendingResult ?: return
        pendingResult = null
        if (requestCode != RC_CREATE &&
            requestCode != RC_OPEN &&
            requestCode != RC_PICK_DOCUMENT
        ) return
        if (requestCode == RC_PICK_DOCUMENT) {
            // 多选时 data.data 是空的，选中的 uri 全在 clipData 里；
            // 单选仍然只有 data.data。两条路都收成一个列表，Dart 侧
            // 不必区分是不是多选。
            val picked = mutableListOf<Map<String, Any?>>()
            val clip = if (resultCode == Activity.RESULT_OK) data?.clipData else null
            if (clip != null) {
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i)?.uri?.let { picked.add(describeDocument(it)) }
                }
            } else if (resultCode == Activity.RESULT_OK) {
                data?.data?.let { picked.add(describeDocument(it)) }
            }
            if (picked.isEmpty()) {
                result.success(null) // 用户取消，回 null，Dart 侧静默收场
            } else {
                result.success(picked)
            }
            return
        }
        val uri: Uri? = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (uri == null) {
            result.success(null) // 用户取消，回 null，Dart 侧静默收场
            return
        }
        result.success(uri.toString())
    }

    /**
     * 导入附件要原文件名（显示用）与声明大小（先判断再读）：
     * 只有 ContentResolver.query 拿得到，光有 uri 是猜不出来的。
     */
    private fun describeDocument(uri: Uri): Map<String, Any?> {
        var displayName: String? = null
        var byteSize: Long? = null
        try {
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (nameIndex >= 0 && !cursor.isNull(nameIndex)) {
                        displayName = cursor.getString(nameIndex)
                    }
                    val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) {
                        byteSize = cursor.getLong(sizeIndex)
                    }
                }
            }
        } catch (e: Exception) {
            // 查不到元数据不是错误：调用方会退回 uri 末段/默认名。
        }
        return hashMapOf(
            "uri" to uri.toString(),
            "displayName" to displayName,
            "byteSize" to byteSize,
        )
    }

    /** 超过调用方声明上限的读取中止信号，只在本类内部流转。 */
    private class TooLargeException(val maxBytes: Int) : Exception("超过 $maxBytes 字节")
}
