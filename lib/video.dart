import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:camera/camera.dart';
import 'package:flutter_quick_video_encoder/flutter_quick_video_encoder.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

// Kamera karelerine shader uygular, mikrofon sesiyle MP4 yapar.
class VideoRecorder {
  VideoRecorder(this.cam, this.program, this.effect);
  final CameraController cam;
  final ui.FragmentProgram program;
  final int effect;
  static const fps = 24;

  final mic = AudioRecorder();
  final clock = Stopwatch();
  StreamSubscription<Uint8List>? audio;
  Future<void> queue = Future.value();
  Future<void>? working;
  String? path;
  Object? failure;
  int written = 0;

  Future<void> start() async {
    if (!await mic.hasPermission()) throw 'Mikrofon izni verilmedi';
    await cam.startImageStream((frame) {
      // Önceki kare bitmediyse bu kareyi atla
      working ??= process(frame)
          .catchError((Object e) {
            failure = e;
          })
          .whenComplete(() => working = null);
    });
  }

  void add(Future<void> Function() job) {
    queue = queue.then((_) => job()).catchError((Object e) {
      failure = e;
    });
  }

  Future<void> process(CameraImage frame) async {
    final step = max(frame.width, frame.height) >= 1000 ? 2 : 1;
    final sw = frame.width ~/ step, sh = frame.height ~/ step;
    final pixels = toRgba(frame, sw, sh, step);
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
        pixels, sw, sh, ui.PixelFormat.rgba8888, done.complete);
    final src = await done.future;

    final front =
        cam.description.lensDirection == CameraLensDirection.front;
    final angle = Platform.isAndroid
        ? cam.description.sensorOrientation
        : (sw > sh ? 90 : 0);
    final turned = angle % 180 != 0;
    // Kodlayıcı için boyutlar 16'nın katı olmalı
    final w = (turned ? sh : sw) ~/ 16 * 16;
    final h = (turned ? sw : sh) ~/ 16 * 16;

    var rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec)..translate(w / 2, h / 2);
    // iOS ön kamera kareleri zaten aynalı gelir
    if (front && Platform.isAndroid) canvas.scale(-1, 1);
    canvas.rotate(angle * pi / 180);
    canvas.drawImage(src, ui.Offset(-sw / 2, -sh / 2), ui.Paint());
    var out = await rec.endRecording().toImage(w, h);
    src.dispose();

    if (effect != 0) {
      final base = out;
      final shader = program.fragmentShader()
        ..setFloat(0, w.toDouble())
        ..setFloat(1, h.toDouble())
        ..setFloat(2, effect.toDouble())
        ..setImageSampler(0, base);
      rec = ui.PictureRecorder();
      ui.Canvas(rec).drawRect(
          ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
          ui.Paint()..shader = shader);
      out = await rec.endRecording().toImage(w, h);
      base.dispose();
      shader.dispose();
    }
    final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
    out.dispose();
    final rgba = data!.buffer.asUint8List();

    if (path == null) await setup(w, h);
    // Cihaz yavaşsa kare tekrarlanır, ses ile süre eşit kalır
    final due = clock.elapsedMilliseconds * fps ~/ 1000 + 1;
    while (written < due) {
      add(() => FlutterQuickVideoEncoder.appendVideoFrame(rgba));
      written++;
    }
    await queue;
  }

  Future<void> setup(int w, int h) async {
    final dir = await getTemporaryDirectory();
    final file = '${dir.path}/booth_${DateTime.now().millisecondsSinceEpoch}.mp4';
    await FlutterQuickVideoEncoder.setup(
        width: w,
        height: h,
        fps: fps,
        videoBitrate: 2500000,
        profileLevel: ProfileLevel.any,
        audioChannels: 1,
        audioBitrate: 64000,
        sampleRate: 44100,
        filepath: file);
    path = file;
    final stream = await mic.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits, sampleRate: 44100, numChannels: 1));
    clock.start();
    audio = stream.listen((pcm) =>
        add(() => FlutterQuickVideoEncoder.appendAudioFrame(pcm)));
  }

  Uint8List toRgba(CameraImage f, int w, int h, int step) {
    final out = Uint8ClampedList(w * h * 4);
    var o = 0;
    for (var row = 0; row < h; row++) {
      for (var col = 0; col < w; col++) {
        final x = col * step, y = row * step;
        final p = f.planes[0];
        if (f.planes.length == 1) {
          // iOS: BGRA
          final i = y * p.bytesPerRow + x * 4;
          out[o] = p.bytes[i + 2];
          out[o + 1] = p.bytes[i + 1];
          out[o + 2] = p.bytes[i];
        } else {
          // Android: YUV420
          final up = f.planes[1], vp = f.planes[2];
          final l = p.bytes[y * p.bytesPerRow + x];
          final u = up.bytes[(y >> 1) * up.bytesPerRow +
                  (x >> 1) * up.bytesPerPixel!] - 128;
          final v = vp.bytes[(y >> 1) * vp.bytesPerRow +
                  (x >> 1) * vp.bytesPerPixel!] - 128;
          out[o] = l + ((1436 * v) >> 10);
          out[o + 1] = l - ((352 * u + 731 * v) >> 10);
          out[o + 2] = l + ((1815 * u) >> 10);
        }
        out[o + 3] = 255;
        o += 4;
      }
    }
    return out.buffer.asUint8List();
  }

  Future<void> stop() async {
    try {
      if (cam.value.isStreamingImages) await cam.stopImageStream();
      await working;
      await audio?.cancel();
      await mic.stop();
      await queue;
      if (path == null) throw failure ?? 'Kayıt çok kısa';
      await FlutterQuickVideoEncoder.finish();
      if (failure != null) throw failure!;
      await Gal.putVideo(path!);
    } finally {
      await mic.dispose();
    }
  }
}