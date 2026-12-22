// lib/download_service.dart
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';

enum Quality {
  eco240(height: 240, totalK: 176, maxVideoK: 120, audioK: 48, label: '240p'),
  balanced360(height: 360, totalK: 320, maxVideoK: 240, audioK: 64, label: '360p');

  const Quality({
    required this.height,
    required this.totalK,
    required this.maxVideoK,
    required this.audioK,
    required this.label,
  });

  final int height, totalK, maxVideoK, audioK;
  final String label;

  /// Teto de vídeo: desconta as faixas de áudio do orçamento total.
  int videoK(int audioTracks) {
    final left = totalK - audioK * audioTracks;
    return left < maxVideoK ? left : maxVideoK;
  }
}

class AudioTrack {
  AudioTrack(this.index, this.language, this.title);

  final int index; // índice absoluto do stream: usado em -map 0:<index>
  final String language;
  final String title;

  bool get isPortuguese {
    final lang = language.toLowerCase();
    final name = title.toLowerCase();
    return const ['por', 'pt', 'pt-br', 'pt-pt', 'pob'].contains(lang) ||
        name.contains('portugu') ||
        name.contains('dublado');
  }

  @override
  String toString() => title.isNotEmpty ? '$title ($language)' : language;
}

enum Phase { idle, downloading, compressing, done, error, cancelled }

class DownloadState {
  const DownloadState(this.phase, {this.progress = 0, this.path, this.message});

  final Phase phase;
  final double progress; // 0..1
  final String? path;
  final String? message;

  bool get busy => phase == Phase.downloading || phase == Phase.compressing;
}

/// Um trabalho por vez. A UI escuta [state].
class DownloadService {
  DownloadService._();
  static final instance = DownloadService._();

  final state = ValueNotifier(const DownloadState(Phase.idle));

  final _dio = Dio();
  CancelToken? _cancelToken;
  int? _sessionId;
  bool _cancelled = false;
  int _lastPercent = -1;

  /// [askAudio] é chamado quando não dá para identificar o português sozinho.
  Future<void> start({
    required String url,
    required String episodeId, // use só letras, números, - e _
    required Quality quality,
    required Future<AudioTrack?> Function(List<AudioTrack>) askAudio,
    bool keepOriginalAudio = true,
  }) async {
    if (state.value.busy) return;
    _cancelled = false;
    _cancelToken = CancelToken();
    _emit(const DownloadState(Phase.downloading));

    File? source;
    File? partial;
    try {
      final dir = await getApplicationDocumentsDirectory();
      source = File('${dir.path}/$episodeId.source');
      partial = File('${dir.path}/$episodeId.part.mp4');
      final output = File('${dir.path}/${episodeId}_${quality.label}.mp4');

      await _startForeground();

      // Fase 1: baixar o original
      await _dio.download(
        url,
        source.path,
        cancelToken: _cancelToken,
        onReceiveProgress: (received, total) {
          if (total > 0) _progress(Phase.downloading, received / total);
        },
      );
      _checkCancelled();

      // Fase 2: analisar as faixas
      final info = (await FFprobeKit.getMediaInformation(source.path))
          .getMediaInformation();
      if (info == null) throw Exception('Arquivo de vídeo inválido.');

      final durationSec = double.tryParse(info.getDuration() ?? '') ?? 0;
      final tracks = <AudioTrack>[
        for (final s in info.getStreams())
          if (s.getType() == 'audio')
            AudioTrack(
              s.getIndex()!,
              '${s.getTags()?['language'] ?? 'und'}',
              '${s.getTags()?['title'] ?? ''}',
            ),
      ];
      if (tracks.isEmpty) throw Exception('O arquivo não tem áudio.');

      AudioTrack? main = tracks.where((t) => t.isPortuguese).firstOrNull;
      main ??= tracks.length == 1 ? tracks.first : await askAudio(tracks);
      if (main == null) _cancelled = true;
      _checkCancelled();

      final selected = [
        main!,
        if (keepOriginalAudio)
          ...tracks.where((t) => t.index != main!.index).take(1),
      ];

      // Fase 3: transcodificar
      _emit(const DownloadState(Phase.compressing));
      await _transcode(
        buildArgs(source.path, partial.path, quality, selected),
        durationSec,
      );
      _checkCancelled();

      await partial.rename(output.path);
      _emit(DownloadState(Phase.done, progress: 1, path: output.path));
    } catch (e) {
      _emit(_cancelled
          ? const DownloadState(Phase.cancelled)
          : DownloadState(Phase.error, message: '$e'));
    } finally {
      // O original e o parcial não ficam ocupando espaço.
      for (final f in [source, partial]) {
        if (f != null && await f.exists()) await f.delete();
      }
      await FlutterForegroundTask.stopService();
    }
  }

  static List<String> buildArgs(
    String input,
    String output,
    Quality q,
    List<AudioTrack> audio,
  ) {
    final videoK = q.videoK(audio.length);
    return [
      '-y',
      '-i', input,
      '-map', '0:v:0',
      for (final t in audio) ...['-map', '0:${t.index}'],
      '-sn', '-dn',
      '-vf', 'scale=-2:min(${q.height}\\,ih)',
      '-fpsmax', '24',
      '-c:v', 'libx264',
      '-preset', 'veryfast',
      '-crf', '28',
      '-maxrate', '${videoK}k',
      '-bufsize', '${videoK * 2}k',
      '-pix_fmt', 'yuv420p',
      '-profile:v', 'main',
      '-c:a', 'aac',
      '-b:a', '${q.audioK}k',
      '-ac', '2',
      '-ar', '44100',
      for (var i = 0; i < audio.length; i++) ...[
        '-metadata:s:a:$i',
        'language=${audio[i].isPortuguese ? 'por' : audio[i].language}',
        '-disposition:a:$i',
        i == 0 ? 'default' : '0',
      ],
      '-movflags', '+faststart',
      output,
    ];
  }

  Future<void> _transcode(List<String> args, double durationSec) async {
    final finished = Completer<void>();
    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (session) async {
        final code = await session.getReturnCode();
        if (ReturnCode.isSuccess(code)) {
          finished.complete();
        } else {
          final logs = await session.getAllLogsAsString() ?? '';
          final tail =
              logs.length > 500 ? logs.substring(logs.length - 500) : logs;
          finished.completeError(Exception('FFmpeg falhou: $tail'));
        }
      },
      null,
      (stats) {
        if (durationSec > 0) {
          final seconds = stats.getTime() / 1000; // getTime() vem em ms
          _progress(Phase.compressing, seconds / durationSec);
        }
      },
    );
    _sessionId = session.getSessionId();
    if (_cancelled) await FFmpegKit.cancel(_sessionId);
    await finished.future;
    _sessionId = null;
  }

  Future<void> cancel() async {
    _cancelled = true;
    _cancelToken?.cancel();
    if (_sessionId != null) await FFmpegKit.cancel(_sessionId);
  }

  void _checkCancelled() {
    if (_cancelled) throw Exception('cancelado');
  }

  void _emit(DownloadState s) {
    _lastPercent = -1;
    state.value = s;
  }

  void _progress(Phase phase, double value) {
    final p = value.clamp(0.0, 1.0);
    final percent = (p * 100).floor();
    if (percent == _lastPercent) return; // evita redesenhar sem necessidade
    _lastPercent = percent;
    state.value = DownloadState(phase, progress: p);
    final verb = phase == Phase.downloading ? 'Baixando' : 'Comprimindo';
    FlutterForegroundTask.updateService(notificationText: '$verb: $percent%');
  }

  /// Mantém o processo vivo no Android enquanto o app está em segundo plano.
  Future<void> _startForeground() async {
    if (!Platform.isAndroid) return;
    await FlutterForegroundTask.requestNotificationPermission();
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'downloads',
        channelName: 'Downloads',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
    await FlutterForegroundTask.startService(
      serviceId: 100,
      serviceTypes: [ForegroundServiceTypes.dataSync],
      notificationTitle: 'Baixando episódio',
      notificationText: 'Preparando...',
    );
  }
}
