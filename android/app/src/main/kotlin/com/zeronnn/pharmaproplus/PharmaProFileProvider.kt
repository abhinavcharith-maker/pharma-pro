package com.zeronnn.pharmaproplus

import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.provider.OpenableColumns
import androidx.core.content.FileProvider

/**
 * Custom FileProvider that guarantees deterministic MIME type and display name
 * metadata for shared PharmaPro database backup files across all receiving Android
 * applications (including WhatsApp, Google Files, Gmail, Google Drive).
 */
class PharmaProFileProvider : FileProvider() {

    override fun getType(uri: Uri): String {
        val superType = try {
            super.getType(uri)
        } catch (_: Exception) {
            null
        }

        if (superType != null && superType != "application/octet-stream" && superType != "application/bin") {
            return superType
        }

        val uriPath = uri.path ?: ""
        if (uriPath.endsWith(".json", ignoreCase = true) || uri.toString().contains(".json")) {
            return "application/json"
        }

        return superType ?: "application/json"
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor {
        val originalCursor = try {
            super.query(uri, projection, selection, selectionArgs, sortOrder)
        } catch (_: Exception) {
            null
        }

        val columns = projection ?: arrayOf(
            OpenableColumns.DISPLAY_NAME,
            OpenableColumns.SIZE
        )

        var hasValidDisplayName = false
        var existingDisplayName: String? = null
        var existingSize: Long? = null

        if (originalCursor != null && originalCursor.count > 0 && originalCursor.moveToFirst()) {
            val nameIdx = originalCursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (nameIdx != -1) {
                existingDisplayName = originalCursor.getString(nameIdx)
                if (!existingDisplayName.isNullOrBlank() && !existingDisplayName.equals("Untitled", ignoreCase = true)) {
                    hasValidDisplayName = true
                }
            }
            val sizeIdx = originalCursor.getColumnIndex(OpenableColumns.SIZE)
            if (sizeIdx != -1) {
                existingSize = originalCursor.getLong(sizeIdx)
            }
        }

        if (hasValidDisplayName && originalCursor != null) {
            originalCursor.moveToPosition(-1)
            return originalCursor
        }

        try { originalCursor?.close() } catch (_: Exception) {}

        // Fallback MatrixCursor providing canonical backup metadata
        val canonicalName = "PharmaPro Backup Data.json"
        val matrixCursor = MatrixCursor(columns, 1)
        val row = matrixCursor.newRow()

        for (col in columns) {
            when (col) {
                OpenableColumns.DISPLAY_NAME -> {
                    val resolvedName = when {
                        !existingDisplayName.isNullOrBlank() && !existingDisplayName.equals("Untitled", ignoreCase = true) -> existingDisplayName
                        uri.lastPathSegment?.endsWith(".json", ignoreCase = true) == true -> uri.lastPathSegment
                        else -> canonicalName
                    }
                    row.add(resolvedName)
                }
                OpenableColumns.SIZE -> {
                    row.add(existingSize ?: 0L)
                }
                else -> {
                    row.add(null)
                }
            }
        }

        return matrixCursor
    }
}
