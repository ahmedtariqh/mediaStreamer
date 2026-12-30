package com.example.media_streamer

import android.content.Intent
import android.database.Cursor
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Bundle
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var playbackBridge: PlaybackBridge? = null
    private var downloadChannel: DownloadChannel? = null
    private val mediaWorker = java.util.concurrent.Executors.newSingleThreadExecutor()
    private val VIEW_CHANNEL = "com.mediastreamer/view_intent"
    private val MEDIA_STORE_CHANNEL = "com.mediastreamer/media_store"
    private val MEDIA_QUERY_CHANNEL = "com.mediastreamer/media_query"
    private var initialFilePath: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        handleViewIntent(intent)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        downloadChannel = DownloadChannel(this, flutterEngine)
        playbackBridge = PlaybackBridge(this, flutterEngine)

        // View intent channel — open files from external apps
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VIEW_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialFile" -> {
                        result.success(initialFilePath)
                        initialFilePath = null
                    }
                    else -> result.notImplemented()
                }
            }

        // MediaStore scan channel — notify system about new files
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEDIA_STORE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scanFile" -> {
                        val filePath = call.arguments as? String
                        if (filePath != null) {
                            MediaScannerConnection.scanFile(this, arrayOf(filePath), null) { _, _ ->
                            }
                            result.success(true)
                        } else {
                            result.error("INVALID_ARG", "File path is null", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Media query channel — query MediaStore for all media files
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEDIA_QUERY_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "queryMedia" -> {
                        val includeVideo = call.argument<Boolean>("includeVideo") ?: true
                        val includeAudio = call.argument<Boolean>("includeAudio") ?: true
                        mediaWorker.execute {
                            try {
                                val mediaFiles = queryAllMedia(includeVideo, includeAudio)
                                runOnUiThread { result.success(mediaFiles) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("QUERY_ERROR", e.message, null) }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        downloadChannel?.onPermissionResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        downloadChannel?.dispose()
        playbackBridge?.dispose()
        mediaWorker.shutdown()
        super.onDestroy()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (playbackBridge?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onPictureInPictureModeChanged(
        value: Boolean,
        config: android.content.res.Configuration,
    ) {
        super.onPictureInPictureModeChanged(value, config)
        playbackBridge?.pipChanged(value)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        playbackBridge?.autoPip()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleViewIntent(intent)

        val path = initialFilePath ?: return
        flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
            MethodChannel(messenger, VIEW_CHANNEL).invokeMethod("openFile", path)
        }
        initialFilePath = null
    }

    private fun handleViewIntent(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        val uri = intent.data ?: return
        val filePath = resolveUri(uri)
        if (filePath != null) {
            initialFilePath = filePath
        }
    }

    /**
     * Query MediaStore for all video and audio files on the device. Returns a list of maps with
     * path, name, size, modified, isVideo.
     */
    private fun queryAllMedia(
        includeVideo: Boolean,
        includeAudio: Boolean,
    ): List<Map<String, Any?>> {
        val results = mutableListOf<Map<String, Any?>>()

        if (includeVideo) {
            queryMediaStore(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, true)?.let {
                results.addAll(it)
            }
        }

        if (includeAudio) {
            queryMediaStore(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, false)?.let {
                results.addAll(it)
            }
        }

        // Sort by date modified descending (newest first)
        results.sortByDescending { (it["modified"] as? Long) ?: 0L }
        return results
    }

    private fun queryMediaStore(uri: Uri, isVideo: Boolean): List<Map<String, Any?>>? {
        val projection =
            arrayOf(
                MediaStore.MediaColumns._ID,
                MediaStore.MediaColumns.TITLE,
                MediaStore.MediaColumns.DATE_ADDED,
                "duration",
                *if (isVideo) emptyArray<String>() else arrayOf("artist", "album"),
                *if (!isVideo && android.os.Build.VERSION.SDK_INT >= 30) arrayOf("genre")
                else emptyArray<String>(),
                MediaStore.MediaColumns.DATA,
                MediaStore.MediaColumns.DISPLAY_NAME,
                MediaStore.MediaColumns.SIZE,
                MediaStore.MediaColumns.DATE_MODIFIED,
            )

        val results = mutableListOf<Map<String, Any?>>()
        var cursor: Cursor? = null

        try {
            cursor =
                contentResolver.query(
                    uri,
                    projection,
                    null,
                    null,
                    "${MediaStore.MediaColumns.DATE_MODIFIED} DESC",
                )

            cursor?.use {
                val idIndex = it.getColumnIndex(MediaStore.MediaColumns._ID)
                val titleIndex = it.getColumnIndex(MediaStore.MediaColumns.TITLE)
                val durationIndex = it.getColumnIndex("duration")
                val addedIndex = it.getColumnIndex(MediaStore.MediaColumns.DATE_ADDED)
                val artistIndex = if (isVideo) -1 else it.getColumnIndex("artist")
                val albumIndex = if (isVideo) -1 else it.getColumnIndex("album")
                val genreIndex =
                    if (isVideo || android.os.Build.VERSION.SDK_INT < 30) -1
                    else it.getColumnIndex("genre")
                val pathIndex = it.getColumnIndex(MediaStore.MediaColumns.DATA)
                val nameIndex = it.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
                val sizeIndex = it.getColumnIndex(MediaStore.MediaColumns.SIZE)
                val modifiedIndex = it.getColumnIndex(MediaStore.MediaColumns.DATE_MODIFIED)

                while (it.moveToNext()) {
                    val path = if (pathIndex >= 0) it.getString(pathIndex) else null
                    val name = if (nameIndex >= 0) it.getString(nameIndex) else null
                    val size = if (sizeIndex >= 0) it.getLong(sizeIndex) else 0L
                    val modified = if (modifiedIndex >= 0) it.getLong(modifiedIndex) else 0L

                    if (path != null && name != null) {
                        val id = if (idIndex >= 0) it.getLong(idIndex) else 0L
                        results.add(
                            mapOf(
                                "path" to path,
                                "name" to name,
                                "size" to size,
                                "modified" to modified,
                                "isVideo" to isVideo,
                                "contentUri" to
                                    android.content.ContentUris.withAppendedId(uri, id).toString(),
                                "title" to ((if (titleIndex >= 0) it.getString(titleIndex) else null) ?: name),
                                "duration" to (if (durationIndex >= 0) it.getLong(durationIndex) else 0L),
                                "added" to ((if (addedIndex >= 0) it.getLong(addedIndex) else 0L) * 1000L),
                                "artist" to ((if (artistIndex >= 0) it.getString(artistIndex) else null) ?: ""),
                                "genre" to ((if (genreIndex >= 0) it.getString(genreIndex) else null) ?: ""),
                                "album" to ((if (albumIndex >= 0) it.getString(albumIndex) else null) ?: ""),
                            )
                        )
                    }
                }
            }
        } catch (e: Exception) {
            // Log but don't crash
        } finally {
            cursor?.close()
        }

        return results
    }

    private fun resolveUri(uri: Uri): String? {
        if (uri.scheme == "file") {
            return uri.path
        }

        if (uri.scheme == "content") {
            try {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
                )
            } catch (_: Exception) {}
            return uri.toString()
        }
        return uri.toString()
    }
}
