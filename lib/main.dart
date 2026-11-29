import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:audio_service/audio_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:file_picker/file_picker.dart';
import 'package:permission_handler/permission_handler.dart';

late PlayMusicAudioHandler audioHandler;
const _audioLibraryChannel = MethodChannel('com.frizzymagma.play_music/audio_library');

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey: "AIzaSyB4fl-TW_HVtW99IXLyExfgiDrm2OkZTuM",
      appId: "1:395736519154:android:e139d66fe6ade95ea61b6b",
      messagingSenderId: "395736519154",
      projectId: "play-music-54f16",
    ),
  );

  audioHandler = await AudioService.init(
    builder: () => PlayMusicAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.frizzymagma.play_music.channel.audio',
      androidNotificationChannelName: 'Play Music Playback',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: false,
    ),
  );

  runApp(const MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Play Music',
    home: LaunchSplash(),
  ));
}

class LaunchSplash extends StatefulWidget {
  const LaunchSplash({super.key});

  @override
  State<LaunchSplash> createState() => _LaunchSplashState();
}

class _LaunchSplashState extends State<LaunchSplash> {
  bool _showAuth = false;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _showAuth = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_showAuth) return const AuthGate();
    return Scaffold(
      body: EpoxyBackground(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.music_note_rounded, size: 78, color: Colors.white),
              const SizedBox(height: 10),
              const Text(
                'Play Music',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 30,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return const MusicPlayerApp();
        }
        return const LoginScreen();
      },
    );
  }
}
class PlayMusicAudioHandler extends BaseAudioHandler {
  final AudioPlayer player = AudioPlayer();
  bool isShuffle = false;
  int currentIndex = 0;
  static const String albumName = 'Dhurandhar 1 Songs';
  static const String albumArt = 'assets/Dhurander.jpg';

  final List<Map<String, String>> builtInSongs = [
    'Dhurandhar - Title Track.mp3',
    'Ez-Ez.mp3',
    'Ishq Jalakar - Karvaan.mp3',
    'Lutt Le Gaya.mp3',
    'Move - Yeh Ishq Ishq.mp3',
    'Naal Nachna.mp3',
    'Ramba Ho.mp3',
    'Run Down The City - Monica.mp3',
    'Shararat.mp3',
    'Teri Ni Kararan.mp3',
  ].map((file) {
    final title = file.replaceFirst(RegExp(r'\.mp3$', caseSensitive: false), '');
    return {
      'title': title,
      'artist': 'Dhurandhar',
      'genre': albumName,
      'file': file,
      'image': albumArt,
      'source': 'asset',
    };
  }).toList();

  List<Map<String, String>> songs = [];
  List<String> hiddenPaths = [];
  VoidCallback? onStateChanged;

  PlayMusicAudioHandler() {
    songs = List.from(builtInSongs);
    player.onPlayerComplete.listen((_) => skipToNext());
  }

  Future<void> loadAndScanStorageSongs() async {
    final prefs = await SharedPreferences.getInstance();
    hiddenPaths = prefs.getStringList('hidden_local_songs') ?? [];

    final savedJson = prefs.getStringList('saved_local_songs') ?? [];
    final loadedLocal = savedJson
        .map((item) => Map<String, String>.from(jsonDecode(item)))
        .where((s) => File(s['file']!).existsSync() && !hiddenPaths.contains(s['file']))
        .toList();

    songs = [...builtInSongs, ...loadedLocal];
    if (currentIndex >= songs.length) currentIndex = 0;
    onStateChanged?.call();

    if (Platform.isAndroid) {
      var status = await Permission.audio.request();
      if (!status.isGranted) status = await Permission.storage.request();
      if (!status.isGranted) {
        await Permission.notification.request();
        throw StateError('Grant audio access to scan songs on this device.');
      }

      final mediaStoreSongs =
          await _audioLibraryChannel.invokeListMethod<Map<Object?, Object?>>(
                'scanAudio',
              ) ??
              const [];
      for (final item in mediaStoreSongs) {
        final path = item['file'] as String?;
        if (path == null ||
            hiddenPaths.contains(path) ||
            songs.any((song) => song['file'] == path)) {
          continue;
        }
        final title = (item['title'] as String?)?.trim();
        final artist = (item['artist'] as String?)?.trim();
        final album = (item['album'] as String?)?.trim();
        songs.add({
          'title': title == null || title.isEmpty
              ? File(path).uri.pathSegments.last
              : title,
          'artist': artist == null || artist.isEmpty ? 'Device Storage' : artist,
          'genre': album == null || album.isEmpty ? 'Saved Local Audio' : album,
          'file': path,
          'source': 'device',
        });
      }
      await saveLocalSongs();
      onStateChanged?.call();
    }
    await Permission.notification.request();
  }
  Future<void> saveLocalSongs() async {
    final prefs = await SharedPreferences.getInstance();
    final localOnly = songs.where((s) => s['source'] == 'device').toList();
    final encoded = localOnly.map((s) => jsonEncode(s)).toList();
    await prefs.setStringList('saved_local_songs', encoded);
    await prefs.setStringList('hidden_local_songs', hiddenPaths);
  }

  Future<void> removeLocalSong(String filePath) async {
    final removedIdx = songs.indexWhere((s) => s['file'] == filePath);
    if (removedIdx == -1) return;

    if (!hiddenPaths.contains(filePath)) {
      hiddenPaths.add(filePath);
    }

    if (currentIndex == removedIdx) {
      await pause();
      currentIndex = 0;
    } else if (currentIndex > removedIdx) {
      currentIndex--;
    }

    songs.removeAt(removedIdx);
    await saveLocalSongs();
    onStateChanged?.call();
  }

  void _updateSystemMediaNotification(bool playing) {
    final current = songs[currentIndex];
    mediaItem.add(MediaItem(
      id: current['file']!,
      album: current['genre'] ?? 'Play Music',
      title: current['title']!,
      artist: current['artist'] ?? 'Play Music',
    ));

    playbackState.add(playbackState.value.copyWith(
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
      ],
      systemActions: const {MediaAction.seek},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: AudioProcessingState.ready,
      playing: playing,
    ));
  }

  Future<void> playIndex(int index) async {
    currentIndex = index;
    await play();
  }

  @override
  Future<void> play() async {
    final current = songs[currentIndex];
    try {
      await player.stop();
      if (current['source'] == 'device') {
        await player.play(DeviceFileSource(current['file']!));
      } else {
        await player.play(AssetSource(current['file']!));
      }
      _updateSystemMediaNotification(true);
      onStateChanged?.call();
    } catch (_) {
      _updateSystemMediaNotification(false);
      onStateChanged?.call();
    }
  }

  @override
  Future<void> pause() async {
    await player.pause();
    _updateSystemMediaNotification(false);
    onStateChanged?.call();
  }

  @override
  Future<void> skipToNext() async {
    if (isShuffle && songs.length > 1) {
      int nextIdx = currentIndex;
      while (nextIdx == currentIndex) {
        nextIdx = Random().nextInt(songs.length);
      }
      currentIndex = nextIdx;
    } else {
      currentIndex = (currentIndex + 1) % songs.length;
    }
    await play();
  }

  @override
  Future<void> skipToPrevious() async {
    currentIndex = (currentIndex - 1 + songs.length) % songs.length;
    await play();
  }
}
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  bool isCreateAccount = false;
  bool isLoading = false;
  String errorMessage = '';

  Future<void> handleAuth() async {
    setState(() {
      errorMessage = '';
      isLoading = true;
    });
    try {
      if (isCreateAccount) {
        await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: emailController.text.trim(),
          password: passwordController.text.trim(),
        );
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: emailController.text.trim(),
          password: passwordController.text.trim(),
        );
      }
    } on FirebaseAuthException catch (e) {
      setState(() => errorMessage = e.message ?? 'Something went wrong!');
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: EpoxyBackground(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.90),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.music_note_rounded, size: 65, color: Color(0xFFFF7A00)),
                  const SizedBox(height: 8),
                  const Text('Play Music',
                      style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Color(0xFFFF7A00))),
                  const SizedBox(height: 4),
                  Text(isCreateAccount ? 'Create an Account' : 'Sign In with Email',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 20),
                  TextField(
                    controller: emailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: 'Email',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(15)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: passwordController,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: 'Password (6+ characters)',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(15)),
                    ),
                  ),
                  if (errorMessage.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(errorMessage, style: const TextStyle(color: Colors.red, fontSize: 13)),
                  ],
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: isLoading ? null : handleAuth,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFF7A00),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      ),
                      child: Text(isCreateAccount ? 'Create Account' : 'Sign In',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      isCreateAccount = !isCreateAccount;
                      errorMessage = '';
                    }),
                    child: Text(
                      isCreateAccount ? 'Already have an account? Sign In' : 'New here? Create an account',
                      style: const TextStyle(color: Color(0xFFFF6E6C), fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
class MusicPlayerApp extends StatefulWidget {
  const MusicPlayerApp({super.key});

  @override
  State<MusicPlayerApp> createState() => _MusicPlayerAppState();
}

class _MusicPlayerAppState extends State<MusicPlayerApp> {
  String selectedCategory = 'Music Library';
  String? selectedPlaylistName;
  Map<String, List<String>> playlists = {};

  @override
  void initState() {
    super.initState();
    audioHandler.onStateChanged = () {
      if (mounted) setState(() {});
    };
    _loadPlaylists();
    _scanStorage();
  }

  Future<void> _loadPlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    final savedPlaylists = prefs.getString('custom_playlists');
    if (savedPlaylists == null) return;
    final decoded = jsonDecode(savedPlaylists) as Map<String, dynamic>;
    if (!mounted) return;
    setState(() {
      playlists = decoded.map(
        (name, files) => MapEntry(name, List<String>.from(files as List)),
      );
    });
  }

  Future<void> _savePlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('custom_playlists', jsonEncode(playlists));
  }

  Future<String?> _showCreatePlaylistDialog() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Create playlist'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(hintText: 'Playlist name'),
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return null;
    if (playlists.keys.any((existing) => existing.toLowerCase() == name.toLowerCase())) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('A playlist with that name already exists.')),
        );
      }
      return null;
    }
    playlists[name] = [];
    await _savePlaylists();
    if (mounted) setState(() {});
    return name;
  }

  Future<void> _addSongToPlaylist(Map<String, String> song) async {
    String? playlistName;
    if (playlists.isEmpty) {
      playlistName = await _showCreatePlaylistDialog();
    } else {
      final selection = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Add to Playlist'),
          children: [
            ...playlists.keys.map(
              (name) => SimpleDialogOption(
                onPressed: () => Navigator.pop(context, name),
                child: Text(name),
              ),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, '__create__'),
              child: const Row(
                children: [
                  Icon(Icons.add_rounded, color: Color(0xFFFF7A00)),
                  SizedBox(width: 8),
                  Text('Create playlist'),
                ],
              ),
            ),
          ],
        ),
      );
      playlistName = selection == '__create__'
          ? await _showCreatePlaylistDialog()
          : selection;
    }
    if (playlistName == null || !mounted) return;
    final files = playlists[playlistName]!;
    if (!files.contains(song['file'])) {
      files.add(song['file']!);
      await _savePlaylists();
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Added to $playlistName')),
        );
      }
    }
  }

  Future<void> _scanStorage() async {
    try {
      await audioHandler.loadAndScanStorageSongs();
    } on PlatformException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not scan device audio: ${error.message ?? error.code}')),
        );
      }
    } on StateError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message)),
        );
      }
    }
  }

  Future<void> findSongsInStorageManually() async {
    var status = await Permission.storage.request();
    if (!status.isGranted) {
      status = await Permission.audio.request();
    }

    try {
      final files = await FilePicker.pickFiles(type: FileType.audio);
      if (files.isNotEmpty) {
        for (var picked in files) {
          if (picked.path != null) {
            audioHandler.hiddenPaths.remove(picked.path);
            final alreadyAdded = audioHandler.songs.any((s) => s['file'] == picked.path);
            if (!alreadyAdded) {
              audioHandler.songs.add({
                'title': picked.name.replaceAll(
                  RegExp(
                    r'\.(mp3|m4a|wav|aac|ogg)$',
                    caseSensitive: false,
                  ),
                  '',
                ),
                'artist': 'Device Storage',
                'genre': 'Saved Local Audio',
                'file': picked.path!,
                'source': 'device',
              });
            }
          }
        }
        await audioHandler.saveLocalSongs();
        setState(() {
          selectedCategory = 'Saved Local Songs';
          selectedPlaylistName = null;
        });
        await audioHandler.playIndex(audioHandler.songs.length - 1);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Storage picker note: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final allSongs = audioHandler.songs;
    final displayedSongs = switch (selectedCategory) {
      PlayMusicAudioHandler.albumName =>
        allSongs.where((song) => song['source'] == 'asset').toList(),
      'Saved Local Songs' =>
        allSongs.where((song) => song['source'] == 'device').toList(),
      'Playlists' when selectedPlaylistName != null =>
        allSongs.where((song) => playlists[selectedPlaylistName]!.contains(song['file'])).toList(),
      'Playlists' => <Map<String, String>>[],
      _ => allSongs,
    };
    final currentSong = allSongs[audioHandler.currentIndex];
    final isPlaying = audioHandler.playbackState.value.playing;
    final hasImage = currentSong['image'] != null && currentSong['image']!.isNotEmpty;
    final pageTitle = selectedPlaylistName ?? selectedCategory;

    return Scaffold(
      backgroundColor: Colors.white,
      drawer: Drawer(
        backgroundColor: Colors.white,
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 48, 20, 22),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFFFF5E62), Color(0xFFFF8008), Color(0xFFFFC837)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.music_note_rounded, size: 42, color: Colors.white),
                  SizedBox(height: 8),
                  Text('Play Music',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white)),
                  Text('Saved Playlists & Library',
                      style: TextStyle(fontSize: 13, color: Colors.white70)),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.library_music_rounded, color: Color(0xFFFF7A00)),
              title: const Text('Music Library', style: TextStyle(fontWeight: FontWeight.bold)),
              selected: selectedCategory == 'Music Library',
              onTap: () {
                setState(() {
                  selectedCategory = 'Music Library';
                  selectedPlaylistName = null;
                });
                Navigator.pop(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.album_rounded, color: Color(0xFFFF8008)),
              title: const Text(
                PlayMusicAudioHandler.albumName,
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              selected: selectedCategory == PlayMusicAudioHandler.albumName,
              onTap: () {
                setState(() {
                  selectedCategory = PlayMusicAudioHandler.albumName;
                  selectedPlaylistName = null;
                });
                Navigator.pop(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.queue_music_rounded, color: Color(0xFFFF5E62)),
              title: const Text('Playlists', style: TextStyle(fontWeight: FontWeight.bold)),
              selected: selectedCategory == 'Playlists',
              onTap: () {
                setState(() {
                  selectedCategory = 'Playlists';
                  selectedPlaylistName = null;
                });
                Navigator.pop(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.playlist_add_check_rounded, color: Color(0xFFFF5E62)),
              title: const Text('Saved Local Songs', style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: const Text('Your saved phone/tablet songs'),
              selected: selectedCategory == 'Saved Local Songs',
              onTap: () {
                setState(() {
                  selectedCategory = 'Saved Local Songs';
                  selectedPlaylistName = null;
                });
                Navigator.pop(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.search_rounded, color: Color(0xFFFFB800)),
              title: const Text('Find Songs In Storage', style: TextStyle(fontWeight: FontWeight.bold)),
              subtitle: const Text('Browse folders if a song is missing'),
              onTap: () {
                Navigator.pop(context);
                findSongsInStorageManually();
              },
            ),
            const Spacer(),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.logout, color: Colors.black54),
              title: const Text('Sign Out'),
              onTap: () async {
                await audioHandler.pause();
                await FirebaseAuth.instance.signOut();
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
      body: EpoxyBackground(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      children: [
                        Builder(
                          builder: (context) => IconButton(
                            icon: const Icon(Icons.menu_rounded, size: 28, color: Color(0xFF2D2D2D)),
                            onPressed: () => Scaffold.of(context).openDrawer(),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            pageTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.queue_music_rounded, color: Color(0xFFFF5E62)),
                          tooltip: 'Playlists',
                          onPressed: () => setState(() {
                            selectedCategory = 'Playlists';
                            selectedPlaylistName = null;
                          }),
                        ),
                        if (selectedCategory == 'Playlists')
                          IconButton(
                            icon: const Icon(Icons.add_rounded, color: Color(0xFFFF5E62)),
                            tooltip: 'Create playlist',
                            onPressed: _showCreatePlaylistDialog,
                          ),
                        IconButton(
                          icon: const Icon(Icons.refresh_rounded, color: Color(0xFFFF7A00)),
                          tooltip: 'Rescan storage for songs',
                          onPressed: _scanStorage,
                        ),
                      ],
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            if (hasImage)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: Image.asset(
                                  currentSong['image']!,
                                  width: 60,
                                  height: 60,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => _defaultArtBox(),
                                ),
                              )
                            else
                              _defaultArtBox(),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    currentSong['title']!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${currentSong['artist']} • ${currentSong['genre']}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            IconButton(
                              onPressed: () => audioHandler.skipToPrevious(),
                              iconSize: 28,
                              icon: const Icon(Icons.skip_previous_rounded),
                            ),
                            ElevatedButton(
                              onPressed: () =>
                                  isPlaying ? audioHandler.pause() : audioHandler.play(),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFFF7A00),
                                foregroundColor: Colors.white,
                                shape: const CircleBorder(),
                                padding: const EdgeInsets.all(12),
                              ),
                              child: Icon(
                                  isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                  size: 26),
                            ),
                            IconButton(
                              onPressed: () => audioHandler.skipToNext(),
                              iconSize: 28,
                              icon: const Icon(Icons.skip_next_rounded),
                            ),
                            GestureDetector(
                              onTap: () {
                                setState(() => audioHandler.isShuffle = !audioHandler.isShuffle);
                                if (audioHandler.isShuffle) audioHandler.skipToNext();
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: audioHandler.isShuffle
                                        ? [const Color(0xFFFF5E62), const Color(0xFFFF8008), const Color(0xFFFFC837)]
                                        : [Colors.grey.shade400, Colors.grey.shade500],
                                  ),
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.shuffle_rounded, color: Colors.white, size: 17),
                                    const SizedBox(width: 4),
                                    Text(
                                      audioHandler.isShuffle ? 'ON' : 'SHUFFLE',
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: [
                        if (selectedCategory == 'Music Library')
                          Card(
                            color: Colors.white.withValues(alpha: 0.9),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: ListTile(
                              contentPadding: const EdgeInsets.all(10),
                              leading: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.asset(
                                  PlayMusicAudioHandler.albumArt,
                                  width: 54,
                                  height: 54,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              title: const Text(
                                PlayMusicAudioHandler.albumName,
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text(
                                '${audioHandler.builtInSongs.length} Dhurandhar songs',
                              ),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () => setState(() {
                                selectedCategory = PlayMusicAudioHandler.albumName;
                                selectedPlaylistName = null;
                              }),
                            ),
                          ),
                        if (selectedCategory == 'Playlists' &&
                            selectedPlaylistName != null)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.arrow_back_rounded),
                            title: const Text('All playlists'),
                            onTap: () => setState(() => selectedPlaylistName = null),
                          ),
                        if (selectedCategory == 'Playlists' &&
                            selectedPlaylistName == null &&
                            playlists.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'No playlists yet. Tap + to create one.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.black54),
                            ),
                          ),
                        if (selectedCategory == 'Playlists' &&
                            selectedPlaylistName == null)
                          ...playlists.entries.map(
                            (entry) => Card(
                              color: Colors.white.withValues(alpha: 0.88),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: ListTile(
                                leading: const Icon(
                                  Icons.queue_music_rounded,
                                  color: Color(0xFFFF5E62),
                                ),
                                title: Text(
                                  entry.key,
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                subtitle: Text('${entry.value.length} songs'),
                                trailing: const Icon(Icons.chevron_right_rounded),
                                onTap: () => setState(() {
                                  selectedPlaylistName = entry.key;
                                }),
                              ),
                            ),
                          ),
                        if (displayedSongs.isEmpty &&
                            (selectedCategory != 'Playlists' ||
                                selectedPlaylistName != null))
                          Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              selectedCategory == 'Saved Local Songs'
                                  ? 'No saved local songs found yet.\nOpen the menu -> Find Songs In Storage!'
                                  : 'This playlist has no available songs yet.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.black54),
                            ),
                          ),
                        ...displayedSongs.map((song) {
                          final realIndex = allSongs.indexOf(song);
                          final isSelected = realIndex == audioHandler.currentIndex;
                          final songHasImg =
                              song['image'] != null && song['image']!.isNotEmpty;

                          return Card(
                            color: isSelected
                                ? const Color(0xFFFF7A00).withValues(alpha: 0.15)
                                : Colors.white.withValues(alpha: 0.85),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: ListTile(
                              dense: true,
                              leading: songHasImg
                                  ? ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: Image.asset(
                                        song['image']!,
                                        width: 42,
                                        height: 42,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) =>
                                            const Icon(Icons.music_note_rounded,
                                                color: Color(0xFFFF7A00)),
                                      ),
                                    )
                                  : CircleAvatar(
                                      radius: 20,
                                      backgroundColor: const Color(0xFFFF7A00)
                                          .withValues(alpha: 0.14),
                                      child: Icon(
                                        isSelected && isPlaying
                                            ? Icons.equalizer_rounded
                                            : Icons.music_note_rounded,
                                        color: const Color(0xFFFF7A00),
                                        size: 20,
                                      ),
                                    ),
                              title: Text(
                                song['title']!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              subtitle: Text('${song['artist']} • ${song['genre']}'),
                              trailing: PopupMenuButton<String>(
                                icon: const Icon(Icons.more_vert_rounded,
                                    color: Colors.black54),
                                onSelected: (value) async {
                                  if (value == 'playlist') {
                                    await _addSongToPlaylist(song);
                                  } else if (value == 'remove') {
                                    await audioHandler.removeLocalSong(song['file']!);
                                  }
                                },
                                itemBuilder: (context) => [
                                  const PopupMenuItem(
                                    value: 'playlist',
                                    child: Row(
                                      children: [
                                        Icon(Icons.playlist_add_rounded,
                                            color: Color(0xFFFF5E62), size: 20),
                                        SizedBox(width: 8),
                                        Text('Add to Playlist'),
                                      ],
                                    ),
                                  ),
                                  if (song['source'] == 'device')
                                    const PopupMenuItem(
                                      value: 'remove',
                                      child: Row(
                                        children: [
                                          Icon(Icons.delete_outline_rounded,
                                              color: Colors.red, size: 20),
                                          SizedBox(width: 8),
                                          Text('Remove from library',
                                              style: TextStyle(color: Colors.red)),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                              onTap: () => audioHandler.playIndex(realIndex),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _defaultArtBox() {
    return Container(
      width: 60,
      height: 60,
      decoration: BoxDecoration(
        color: const Color(0xFFFF7A00).withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
      ),
      child: const Icon(Icons.music_note_rounded, size: 32, color: Color(0xFFFF7A00)),
    );
  }
}
class EpoxyBackground extends StatelessWidget {
  final Widget child;
  const EpoxyBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Container(color: Colors.white),
        Positioned.fill(
          child: CustomPaint(
            painter: EpoxySpillPainter(),
          ),
        ),
        child,
      ],
    );
  }
}

class EpoxySpillPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final topPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFFF5E62), Color(0xFFFF8008)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height * 0.45));

    final topPath = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * 0.85, 0)
      ..cubicTo(
        size.width * 0.75, size.height * 0.16,
        size.width * 0.42, size.height * 0.10,
        size.width * 0.30, size.height * 0.24,
      )
      ..cubicTo(
        size.width * 0.18, size.height * 0.36,
        size.width * 0.08, size.height * 0.28,
        0, size.height * 0.38,
      )
      ..close();

    canvas.drawPath(topPath, topPaint);

    final topGoldRibbon = Paint()
      ..color = const Color(0xFFFFB800).withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;

    final ribbonPath = Path()
      ..moveTo(0, size.height * 0.40)
      ..cubicTo(
        size.width * 0.10, size.height * 0.30,
        size.width * 0.20, size.height * 0.38,
        size.width * 0.32, size.height * 0.26,
      )
      ..cubicTo(
        size.width * 0.44, size.height * 0.12,
        size.width * 0.77, size.height * 0.18,
        size.width * 0.88, 0,
      );

    canvas.drawPath(ribbonPath, topGoldRibbon);

    final bottomPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFFF8008), Color(0xFFFFC837)],
      ).createShader(Rect.fromLTWH(0, size.height * 0.55, size.width, size.height * 0.45));

    final bottomPath = Path()
      ..moveTo(size.width, size.height)
      ..lineTo(size.width * 0.12, size.height)
      ..cubicTo(
        size.width * 0.25, size.height * 0.84,
        size.width * 0.55, size.height * 0.90,
        size.width * 0.70, size.height * 0.76,
      )
      ..cubicTo(
        size.width * 0.82, size.height * 0.64,
        size.width * 0.92, size.height * 0.70,
        size.width, size.height * 0.60,
      )
      ..close();

    canvas.drawPath(bottomPath, bottomPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
