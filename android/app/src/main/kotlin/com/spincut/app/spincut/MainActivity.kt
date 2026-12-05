package com.spincut.app.spincut

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.telephony.TelephonyManager
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class MainActivity : FlutterActivity() {

    private val channelName = "com.spincut.app/native"
    private var pendingPhoneResult: MethodChannel.Result? = null
    private val phoneRequestCode = 4711

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPhoneNumber" -> result.success(readLineNumber())
                    "requestPhoneNumber" -> requestLineNumber(result)
                    "saveVideoToGallery" -> saveVideoToGallery(call, result)
                    "sendViaWhatsApp" -> sendViaWhatsApp(call, result)
                    "setKeepScreenOn" -> setKeepScreenOn(call, result)
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Keeps the display awake while a spin renders. A render can outlast the
     * screen timeout, and a sleeping display throttles the CPU and can suspend
     * the process mid-encode. Cleared as soon as the render finishes.
     */
    private fun setKeepScreenOn(call: MethodCall, result: MethodChannel.Result) {
        val on = call.argument<Boolean>("on") ?: false
        if (on) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        result.success(null)
    }

    private fun readLineNumber(): String? {
        if (!hasPhonePermission()) return null
        return try {
            val tm = getSystemService(TELEPHONY_SERVICE) as TelephonyManager
            @Suppress("DEPRECATION")
            val number = tm.line1Number
            if (number.isNullOrBlank()) null else number.trim()
        } catch (_: Exception) {
            null
        }
    }

    private fun phonePermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(Manifest.permission.READ_PHONE_NUMBERS, Manifest.permission.READ_PHONE_STATE)
        } else {
            arrayOf(Manifest.permission.READ_PHONE_STATE)
        }

    private fun hasPhonePermission(): Boolean = phonePermissions().all {
        ContextCompat.checkSelfPermission(this, it) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestLineNumber(result: MethodChannel.Result) {
        if (pendingPhoneResult != null) {
            result.error("busy", "A phone request is already running", null)
            return
        }
        if (hasPhonePermission()) {
            result.success(readLineNumber())
            return
        }
        pendingPhoneResult = result
        ActivityCompat.requestPermissions(this, phonePermissions(), phoneRequestCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != phoneRequestCode) return
        val reply = pendingPhoneResult ?: return
        pendingPhoneResult = null
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            reply.error("denied", "Permission to read the phone number was refused", null)
            return
        }
        reply.success(readLineNumber())
    }

    private fun saveVideoToGallery(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path")
        val title = call.argument<String>("title") ?: "spincut"
        if (path.isNullOrBlank()) {
            result.error("badArgs", "No video path supplied", null)
            return
        }
        val source = File(path)
        if (!source.exists()) {
            result.error("missingFile", "Video not found: $path", null)
            return
        }
        try {
            val saved = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                publishWithMediaStore(source, title)
            } else {
                publishLegacy(source, title)
            }
            result.success(saved)
        } catch (e: Exception) {
            result.error("saveFailed", e.message ?: "Could not save the video", null)
        }
    }

    private fun publishWithMediaStore(source: File, title: String): String {
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, "$title.mp4")
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.RELATIVE_PATH, "DCIM/SpinCut")
            put(MediaStore.Video.Media.DATE_TAKEN, System.currentTimeMillis())
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        val resolver = contentResolver
        val collection = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val item = resolver.insert(collection, values)
            ?: error("MediaStore rejected the insert")

        resolver.openOutputStream(item)?.use { out ->
            source.inputStream().use { it.copyTo(out) }
        } ?: error("MediaStore gave no writable stream")

        values.clear()
        values.put(MediaStore.Video.Media.IS_PENDING, 0)
        resolver.update(item, values, null, null)
        return item.toString()
    }

    @Suppress("DEPRECATION")
    private fun publishLegacy(source: File, title: String): String {
        val galleryDir = getExternalFilesDir(null)?.let { base -> File(base, "gallery") }
            ?: getFilesDir()
        if (!galleryDir.exists()) galleryDir.mkdirs()
        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        val safe = title.replace(Regex("[^A-Za-z0-9_-]"), "_")
        val target = File(galleryDir, "${safe}_$stamp.mp4")
        source.copyTo(target, overwrite = true)
        sendBroadcast(Intent(Intent.ACTION_MEDIA_SCANNER_SCAN_FILE, Uri.fromFile(target)))
        return target.absolutePath
    }

    /**
     * Gets the spin into the guest's own WhatsApp thread.
     *
     * ACTION_SEND with a wa.me data URI is not a thing: WhatsApp ignores the
     * data and opens its own contact picker (verified on this device). The
     * supported direct-send hook is the `android.intent.extra.TEXT`-style JID
     * extras below, so the number is carried as a WhatsApp JID instead.
     */
    private fun sendViaWhatsApp(call: MethodCall, result: MethodChannel.Result) {
        val uriText = call.argument<String>("uri")
        if (uriText.isNullOrBlank()) {
            result.error("badArgs", "No gallery URI supplied", null)
            return
        }
        val digits = (call.argument<String>("phone") ?: "").replace(Regex("[^0-9]"), "")
        val caption = call.argument<String>("caption") ?: ""
        val videoUri = try {
            Uri.parse(uriText)
        } catch (_: Exception) {
            result.error("badUri", "Unreadable URI: $uriText", null)
            return
        }

        val send = Intent(Intent.ACTION_SEND).apply {
            type = "video/mp4"
            putExtra(Intent.EXTRA_STREAM, videoUri)
            if (caption.isNotEmpty()) putExtra(Intent.EXTRA_TEXT, caption)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            // A bare national number cannot address anyone; only a full
            // international number without the + reaches a specific chat.
            if (digits.length >= 10 && !digits.startsWith("0")) {
                putExtra("jid", "${digits}@s.whatsapp.net")
                putExtra("chat", "true")
            }
            val whatsapp = whatsappPackage()
            if (whatsapp.isNotEmpty()) setPackage(whatsapp)
        }

        if (launch(send)) {
            result.success(true)
            return
        }
        // A pinned app can refuse an OEM share sheet. Unpin it before falling
        // back so the chooser can offer every installed handler.
        send.setPackage(null)
        if (launch(Intent.createChooser(send, "Send spin"))) {
            result.success(false)
        } else {
            result.error("handoffFailed", "No app could open the video", null)
        }
    }

    /** Prefers the consumer app; WhatsApp Business is the fallback. */
    private fun whatsappPackage(): String {
        val pm = packageManager
        for (candidate in listOf(WHATSAPP_PACKAGE, WHATSAPP_BUSINESS_PACKAGE)) {
            try {
                pm.getPackageInfo(candidate, 0)
                return candidate
            } catch (_: PackageManager.NameNotFoundException) {
                // Try the next one.
            }
        }
        // Neither present: leave the package unset so any handler can take it.
        return ""
    }

    private fun launch(intent: Intent): Boolean = try {
        startActivity(intent)
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        // Some OEM builds reject an explicit package pin.
        false
    }

    companion object {
        private const val WHATSAPP_PACKAGE = "com.whatsapp"
        private const val WHATSAPP_BUSINESS_PACKAGE = "com.whatsapp.w4b"
    }
}
