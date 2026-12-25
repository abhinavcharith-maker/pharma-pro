package com.zeronnn.pharmaproplus

import android.content.ClipData
import android.content.ClipDescription
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val STORAGE_CHANNEL = "com.pharmacy.pro/storage"
    private var storageMethodChannel: MethodChannel? = null
    private var pendingExternalBackup: Map<String, String>? = null
    private val ioExecutor = Executors.newSingleThreadExecutor()

    override fun onDestroy() {
        ioExecutor.shutdown()
        super.onDestroy()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableHighRefreshRate()
        handleIncomingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        enableHighRefreshRate()
    }

    private fun handleIncomingIntent(incomingIntent: Intent?) {
        if (incomingIntent == null) return
        val action = incomingIntent.action
        if (action != Intent.ACTION_VIEW && action != Intent.ACTION_SEND) return

        val uri: Uri? = when (action) {
            Intent.ACTION_VIEW -> incomingIntent.data
            Intent.ACTION_SEND -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    incomingIntent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    incomingIntent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
            }
            else -> null
        }

        if (uri == null) return

        try {
            val backupInfo = copyUriToInternalCache(uri)
            if (backupInfo != null) {
                pendingExternalBackup = backupInfo
                storageMethodChannel?.invokeMethod("onExternalBackupReceived", backupInfo)
            }
        } catch (e: Exception) {
            Log.e("MainActivity", "Error handling external backup intent", e)
        } finally {
            // Nullify action and data on intent to prevent re-trigger on recreation
            incomingIntent.action = null
            incomingIntent.data = null
        }
    }

    private fun copyUriToInternalCache(uri: Uri): Map<String, String>? {
        return try {
            var displayName = "PharmaPro_External_Backup.json"
            if (uri.scheme == "content") {
                val cursor = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                cursor?.use {
                    if (it.moveToFirst()) {
                        val nameCol = it.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (nameCol != -1) {
                            val name = it.getString(nameCol)
                            if (!name.isNullOrBlank()) {
                                displayName = name
                            }
                        }
                    }
                }
            } else if (uri.scheme == "file") {
                val path = uri.path
                if (path != null) {
                    val name = File(path).name
                    if (name.isNotBlank()) {
                        displayName = name
                    }
                }
            }

            val targetDir = File(cacheDir, "incoming_backups")
            if (!targetDir.exists()) {
                targetDir.mkdirs()
            }
            val targetFile = File(targetDir, "external_backup_${System.currentTimeMillis()}.json")
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(targetFile).use { output ->
                    input.copyTo(output)
                }
            } ?: return null

            if (!targetFile.exists() || targetFile.length() == 0L) {
                return null
            }

            mapOf(
                "path" to targetFile.absolutePath,
                "fileName" to displayName
            )
        } catch (e: Exception) {
            Log.e("MainActivity", "Failed to cache external file: ${e.message}")
            null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        enableHighRefreshRate()

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, STORAGE_CHANNEL)
        storageMethodChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getClockInfo" -> {
                    try {
                        val elapsedRealtime = android.os.SystemClock.elapsedRealtime()
                        val currentTimeMillis = System.currentTimeMillis()
                        val bootTimeMillis = currentTimeMillis - elapsedRealtime
                        result.success(mapOf(
                            "elapsedRealtimeMs" to elapsedRealtime,
                            "currentTimeMs" to currentTimeMillis,
                            "bootTimeMs" to bootTimeMillis
                        ))
                    } catch (e: Exception) {
                        result.error("CLOCK_ERROR", e.localizedMessage, null)
                    }
                }
                "getPendingExternalBackup" -> {
                    val backup = pendingExternalBackup
                    pendingExternalBackup = null // Consumed once, safe against duplicate intents
                    result.success(backup)
                }
                "clearPendingExternalBackup" -> {
                    pendingExternalBackup = null
                    result.success(true)
                }
                "readContentUri" -> {
                    val uriString = call.argument<String>("uri")
                    if (uriString == null) {
                        result.error("INVALID_ARGS", "Missing uri", null)
                        return@setMethodCallHandler
                    }
                    ioExecutor.execute {
                        try {
                            val uri = Uri.parse(uriString)
                            val bytes = contentResolver.openInputStream(uri)?.use { stream ->
                                stream.readBytes()
                            }
                            runOnUiThread {
                                if (bytes != null) {
                                    result.success(bytes)
                                } else {
                                    result.error("NOT_FOUND", "Could not open stream for uri: $uriString", null)
                                }
                            }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("READ_FAILED", e.localizedMessage, null)
                            }
                        }
                    }
                }
                "shareFile" -> {
                    val filePath = call.argument<String>("filePath")
                    val rawMimeType = call.argument<String>("mimeType") ?: "application/json"
                    val mimeType = if (rawMimeType.isNotBlank()) rawMimeType else "application/json"
                    val title = call.argument<String>("title") ?: "Share Backup File"
                    val subject = call.argument<String>("subject") ?: "PharmaPro Backup"
                    val displayName = call.argument<String>("displayName") ?: "PharmaPro Backup Data.json"

                    if (filePath == null) {
                        result.error("INVALID_ARGS", "Missing filePath", null)
                        return@setMethodCallHandler
                    }

                    try {
                        val file = File(filePath)
                        if (!file.exists()) {
                            result.error("FILE_NOT_FOUND", "File does not exist: $filePath", null)
                            return@setMethodCallHandler
                        }
                        val fileSize = file.length()
                        val authority = "${applicationContext.packageName}.fileprovider"
                        val contentUri = FileProvider.getUriForFile(this, authority, file)

                        val clipItem = ClipData.Item(contentUri)
                        val clipDesc = ClipDescription(displayName, arrayOf(mimeType, "application/json"))
                        val clipDataObj = ClipData(clipDesc, clipItem)

                        val shareIntent = Intent(Intent.ACTION_SEND).apply {
                            type = mimeType
                            putExtra(Intent.EXTRA_STREAM, contentUri)
                            putExtra(Intent.EXTRA_SUBJECT, subject)
                            putExtra(Intent.EXTRA_TITLE, displayName)
                            clipData = clipDataObj
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }

                        val chooser = Intent.createChooser(shareIntent, title).apply {
                            clipData = clipDataObj
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }

                        // Explicitly grant URI permission to all potential matching receiver activities
                        try {
                            val resInfoList = packageManager.queryIntentActivities(
                                Intent(Intent.ACTION_SEND).apply { type = mimeType },
                                PackageManager.MATCH_DEFAULT_ONLY
                            )
                            for (resolveInfo in resInfoList) {
                                try {
                                    grantUriPermission(resolveInfo.activityInfo.packageName, contentUri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                } catch (_: Exception) {}
                            }
                        } catch (_: Exception) {}

                        // Explicitly grant to known messaging & file targets (WhatsApp, Gmail, etc.)
                        listOf("com.whatsapp", "com.whatsapp.w4b", "com.google.android.gm", "com.google.android.apps.docs").forEach { pkg ->
                            try {
                                grantUriPermission(pkg, contentUri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            } catch (_: Exception) {}
                        }

                        startActivity(chooser)
                        result.success(fileSize)
                    } catch (e: Exception) {
                        result.error("SHARE_FAILED", e.localizedMessage, null)
                    }
                }
                "saveToDownloads" -> {
                    val fileName = call.argument<String>("fileName") ?: "Pharmacy Automatic Backup.json"
                    val contentBytes = call.argument<ByteArray>("bytes")
                        ?: call.argument<String>("content")?.toByteArray(Charsets.UTF_8)
                    val mimeType = call.argument<String>("mimeType") ?: "application/json"

                    if (contentBytes == null) {
                        result.error("INVALID_ARGS", "Missing content/bytes", null)
                        return@setMethodCallHandler
                    }

                    ioExecutor.execute {
                        try {
                            val savedPath = saveFileToPublicDownloads(fileName, contentBytes, mimeType)
                            runOnUiThread {
                                result.success(savedPath)
                            }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("SAVE_FAILED", e.localizedMessage, null)
                            }
                        }
                    }
                }
                "openInternetSettings" -> {
                    try {
                        val opened = openNetworkOrInternetSettings()
                        result.success(opened)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun openNetworkOrInternetSettings(): Boolean {
        val candidates = mutableListOf<Intent>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            candidates.add(Intent(Settings.Panel.ACTION_INTERNET_CONNECTIVITY))
        }
        candidates.add(Intent(Settings.ACTION_WIFI_SETTINGS))
        candidates.add(Intent(Settings.ACTION_WIRELESS_SETTINGS))
        candidates.add(Intent(Settings.ACTION_SETTINGS))

        for (candidate in candidates) {
            try {
                candidate.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (candidate.resolveActivity(packageManager) != null) {
                    startActivity(candidate)
                    return true
                }
            } catch (_: Exception) {}
        }
        return false
    }

    private fun saveFileToPublicDownloads(fileName: String, bytes: ByteArray, mimeType: String): String {
        val downloadsDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        if (!downloadsDir.exists()) {
            try { downloadsDir.mkdirs() } catch (_: Exception) {}
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = applicationContext.contentResolver
            val collection = MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            val projection = arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME)
            val selection = "${MediaStore.MediaColumns.DISPLAY_NAME} = ?"
            val selectionArgs = arrayOf(fileName)

            // 1. Clean up any stray duplicate MediaStore entries for duplicate files (parameterized to prevent SQL errors on quotes)
            val baseNameWithoutExt = if (fileName.endsWith(".json")) fileName.removeSuffix(".json") else fileName
            try {
                val dupSelection =
                    "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ? OR " +
                    "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ? OR " +
                    "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ? OR " +
                    "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ?"
                val dupSelectionArgs = arrayOf(
                    "$baseNameWithoutExt (%).json",
                    "${baseNameWithoutExt}_%.json",
                    "blockDB (%).json",
                    "blockDB_%.json"
                )
                resolver.query(collection, projection, dupSelection, dupSelectionArgs, null)?.use { cursor ->
                    while (cursor.moveToNext()) {
                        val dupId = cursor.getLong(cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID))
                        val dupUri = ContentUris.withAppendedId(collection, dupId)
                        try { resolver.delete(dupUri, null, null) } catch (_: Exception) {}
                    }
                }
            } catch (_: Exception) {}

            // 2. Query for existing entry matching the exact filename
            var primaryUri: Uri? = null
            var stalePrimaryUriToReplace: Uri? = null
            val extraUris = mutableListOf<Uri>()

            try {
                resolver.query(collection, projection, selection, selectionArgs, null)?.use { cursor ->
                    while (cursor.moveToNext()) {
                        val id = cursor.getLong(cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID))
                        val uri = ContentUris.withAppendedId(collection, id)
                        if (primaryUri == null) {
                            primaryUri = uri
                        } else {
                            extraUris.add(uri)
                        }
                    }
                }
            } catch (_: Exception) {}

            // Delete any secondary duplicate entries matching the exact filename
            for (extraUri in extraUris) {
                try { resolver.delete(extraUri, null, null) } catch (_: Exception) {}
            }

            var writeSuccessful = false

            // 3. If existing entry found, update it in-place
            val existingPrimaryUri = primaryUri
            if (existingPrimaryUri != null) {
                try {
                    resolver.openOutputStream(existingPrimaryUri, "rwt")?.use { stream ->
                        if (stream is FileOutputStream) {
                            stream.channel.truncate(0)
                        }
                        stream.write(bytes)
                        stream.flush()
                    } ?: throw IllegalStateException("Failed to open stream for existing entry")
                    writeSuccessful = true
                } catch (_: Exception) {
                    // Defer deleting the previous valid backup until replacement write succeeds.
                    stalePrimaryUriToReplace = existingPrimaryUri
                    primaryUri = null
                }
            }

            // 4. If not written yet, try direct file write or insert new MediaStore entry atomically via IS_PENDING
            if (!writeSuccessful) {
                val targetFile = File(downloadsDir, fileName)
                var directWriteOk = false
                if (targetFile.exists() && targetFile.canWrite()) {
                    try {
                        val tmpFile = File(downloadsDir, "$fileName.tmp")
                        FileOutputStream(tmpFile).use { s ->
                            s.write(bytes)
                            s.flush()
                        }
                        if (tmpFile.length() == bytes.size.toLong()) {
                            if (tmpFile.renameTo(targetFile) || (targetFile.delete() && tmpFile.renameTo(targetFile))) {
                                directWriteOk = true
                                MediaScannerConnection.scanFile(applicationContext, arrayOf(targetFile.absolutePath), arrayOf(mimeType), null)
                                return targetFile.absolutePath
                            }
                        }
                    } catch (_: Exception) {}
                }

                if (!directWriteOk) {
                    val contentValues = ContentValues().apply {
                        put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                        put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                        put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                        put(MediaStore.MediaColumns.IS_PENDING, 1)
                    }
                    val insertedUri = resolver.insert(collection, contentValues)
                        ?: throw IllegalStateException("Failed to create MediaStore entry for $fileName")

                    try {
                        resolver.openOutputStream(insertedUri, "rwt")?.use { stream ->
                            if (stream is FileOutputStream) {
                                stream.channel.truncate(0)
                            }
                            stream.write(bytes)
                            stream.flush()
                        } ?: throw IllegalStateException("Failed to open output stream for $insertedUri")

                        // Delete previous stale entry only after new write succeeded, then clear IS_PENDING.
                        if (stalePrimaryUriToReplace != null) {
                            try { resolver.delete(stalePrimaryUriToReplace, null, null) } catch (_: Exception) {}
                        }
                        val publishValues = ContentValues().apply {
                            put(MediaStore.MediaColumns.IS_PENDING, 0)
                            put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                        }
                        try {
                            resolver.update(insertedUri, publishValues, null, null)
                        } catch (_: Exception) {
                            val clearPendingOnly = ContentValues().apply {
                                put(MediaStore.MediaColumns.IS_PENDING, 0)
                            }
                            try { resolver.update(insertedUri, clearPendingOnly, null, null) } catch (_: Exception) {}
                        }
                    } catch (e: Exception) {
                        try { resolver.delete(insertedUri, null, null) } catch (_: Exception) {}
                        throw e
                    }

                    primaryUri = insertedUri
                }
            }

            val directFile = File(downloadsDir, fileName)
            if (directFile.exists()) {
                MediaScannerConnection.scanFile(applicationContext, arrayOf(directFile.absolutePath), arrayOf(mimeType), null)
                return directFile.absolutePath
            }
            return primaryUri?.toString() ?: directFile.absolutePath
        } else {
            val targetFile = File(downloadsDir, fileName)
            val tmpFile = File(downloadsDir, "$fileName.tmp")
            FileOutputStream(tmpFile).use { stream ->
                stream.write(bytes)
                stream.flush()
            }
            if (targetFile.exists()) {
                targetFile.delete()
            }
            tmpFile.renameTo(targetFile)
            MediaScannerConnection.scanFile(applicationContext, arrayOf(targetFile.absolutePath), arrayOf(mimeType), null)
            return targetFile.absolutePath
        }
    }

    private fun enableHighRefreshRate() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val currentWindow = window ?: return
                val currentDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    display
                } else {
                    @Suppress("DEPRECATION")
                    currentWindow.windowManager.defaultDisplay
                }

                if (currentDisplay != null) {
                    val supportedModes = currentDisplay.supportedModes
                    var maxFps = 0.0f
                    var targetModeId = 0
                    for (mode in supportedModes) {
                        // Look for 120Hz or 144Hz high refresh rate modes
                        if (mode.refreshRate > maxFps) {
                            maxFps = mode.refreshRate
                            targetModeId = mode.modeId
                        }
                    }

                    if (targetModeId != 0) {
                        val layoutParams = currentWindow.attributes
                        layoutParams.preferredDisplayModeId = targetModeId
                        currentWindow.attributes = layoutParams
                    }
                }
            } catch (e: Exception) {
                // Graceful fallback for devices restricting display mode overrides
            }
        }
    }
}
