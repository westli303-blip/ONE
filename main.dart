// lib/main.dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'download_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const MaterialApp(home: EpisodePage()));
}

class EpisodePage extends StatefulWidget {
  const EpisodePage({super.key});

  @override
  State<EpisodePage> createState() => _EpisodePageState();
}

class _EpisodePageState extends State<EpisodePage> {
  // Link direto de um arquivo que você tenha direito de baixar.
  final urlField = TextEditingController();

  final service = DownloadService.instance;

  Future<AudioTrack?> _askAudio(List<AudioTrack> tracks) async {
    if (!mounted) return null;
    return showDialog<AudioTrack>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Qual é a faixa dublada?'),
        children: [
          for (final (i, t) in tracks.indexed)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, t),
              child: Text('Faixa ${i + 1}: $t'),
            ),
        ],
      ),
    );
  }

  void _start(Quality quality) {
    final url = urlField.text.trim();
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cole o link do vídeo primeiro.')),
      );
      return;
    }
    service.start(
      url: url,
      episodeId: 'serie1_s01e01',
      quality: quality,
      askAudio: _askAudio,
    );
  }

  @override
  void dispose() {
    urlField.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Episódio 1')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: ValueListenableBuilder<DownloadState>(
          valueListenable: service.state,
          builder: (context, s, _) {
            final percent = (s.progress * 100).floor();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: urlField,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Link do vídeo',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed:
                      s.busy ? null : () => _start(Quality.balanced360),
                  icon: const Icon(Icons.download),
                  label: const Text('Baixar 360p (Dublado)'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: s.busy ? null : () => _start(Quality.eco240),
                  icon: const Icon(Icons.data_saver_on),
                  label: const Text('Baixar 240p (Economia Extrema)'),
                ),
                const SizedBox(height: 24),
                if (s.busy) ...[
                  LinearProgressIndicator(value: s.progress),
                  const SizedBox(height: 8),
                  Text(s.phase == Phase.downloading
                      ? 'Baixando: $percent%'
                      : 'Comprimindo: $percent%'),
                  TextButton(
                    onPressed: service.cancel,
                    child: const Text('Cancelar'),
                  ),
                ],
                if (s.phase == Phase.done)
                  FilledButton.tonalIcon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PlayerPage(path: s.path!),
                      ),
                    ),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(
                      'Assistir (${(File(s.path!).lengthSync() / 1e6).toStringAsFixed(1)} MB)',
                    ),
                  ),
                if (s.phase == Phase.cancelled) const Text('Cancelado.'),
                if (s.phase == Phase.error)
                  Expanded(
                    child: SingleChildScrollView(child: Text(s.message!)),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.path});
  final String path;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player player = Player();
  late final VideoController controller = VideoController(player);

  @override
  void initState() {
    super.initState();
    player.open(Media(widget.path));
  }

  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Assistir'),
        actions: [
          StreamBuilder<Tracks>(
            stream: player.stream.tracks,
            initialData: player.state.tracks,
            builder: (context, snapshot) {
              // "auto" e "no" são opções internas do player, não faixas.
              final audio = snapshot.data!.audio
                  .where((t) => t.id != 'auto' && t.id != 'no')
                  .toList();
              if (audio.length < 2) return const SizedBox.shrink();
              return PopupMenuButton<AudioTrack>(
                icon: const Icon(Icons.audiotrack),
                onSelected: player.setAudioTrack,
                itemBuilder: (_) => [
                  for (final t in audio)
                    PopupMenuItem(
                      value: t,
                      child: Text(t.language == 'por'
                          ? 'Português'
                          : t.title ?? t.language ?? 'Faixa ${t.id}'),
                    ),
                ],
              );
            },
          ),
        ],
      ),
      body: Center(child: Video(controller: controller)),
    );
  }
}
