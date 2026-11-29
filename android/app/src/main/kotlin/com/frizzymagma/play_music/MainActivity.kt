package com.frizzymagma.play_music

import android.provider.MediaStore
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private val supportedAudioExtensions = setOf(
        "mp3", "m4a", "wav", "aac", "ogg",
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.frizzymagma.play_music/audio_library",
        ).setMethodCallHandler { call, result ->
            if (call.method != "scanAudio") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val songs = mutableListOf<Map<String, String>>()
            val projection = arrayOf(
                MediaStore.Audio.Media.DISPLAY_NAME,
                MediaStore.Audio.Media.DATA,
                MediaStore.Audio.Media.TITLE,
                MediaStore.Audio.Media.ARTIST,
                MediaStore.Audio.Media.ALBUM,
            )
            val cursor = contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                projection,
                null,
                null,
                "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE ASC",
            )
            if (cursor == null) {
                result.error("MEDIA_STORE_QUERY_FAILED", "Could not query device audio.", null)
                return@setMethodCallHandler
            }
            cursor.use { mediaCursor ->
                val displayNameColumn =
                    mediaCursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DISPLAY_NAME)
                val pathColumn = mediaCursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)
                val titleColumn = mediaCursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
                val artistColumn = mediaCursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
                val albumColumn = mediaCursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
                while (mediaCursor.moveToNext()) {
                    val displayName = mediaCursor.getString(displayNameColumn) ?: continue
                    val extension = displayName.substringAfterLast('.', "").lowercase()
                    if (extension !in supportedAudioExtensions) continue
                    val path = mediaCursor.getString(pathColumn) ?: continue
                    val title = mediaCursor.getString(titleColumn)
                    songs.add(
                        mapOf(
                            "file" to path,
                            "title" to (title?.takeIf { it.isNotBlank() }
                                ?: displayName.substringBeforeLast('.')),
                            "artist" to (mediaCursor.getString(artistColumn) ?: ""),
                            "album" to (mediaCursor.getString(albumColumn) ?: ""),
                        ),
                    )
                }
            }
            result.success(songs)
        }
    }
}
