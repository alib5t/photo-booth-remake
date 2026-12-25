import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'video.dart';

// Her sayfada 9 efekt; ortadaki (0) normal görüntü
const pages = [
  [1, 2, 3, 4, 0, 5, 6, 7, 8],
  [9, 10, 11, 12, 0, 13, 14, 15, 16],
  [17, 18, 19, 20, 0, 21, 22, 23, 24],
];
const names = [
  'Normal', 'Sepya', 'Siyah Beyaz', 'Işıltı', 'Çizgi Roman', 'Renkli Kalem',
  'Termal', 'Röntgen', 'Pop Art', 'Şişkinlik', 'Göçük', 'Girdap', 'Sıkıştır',
  'Ayna', 'Işık Tüneli', 'Balık Gözü', 'Esnet', 'Kaleydoskop', 'Dörtlü',
  'Piksel', 'Negatif', 'Dalga', 'Neon', 'Nostalji', 'Renk Kayması',
];

late final ui.FragmentProgram program;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  program = await ui.FragmentProgram.fromAsset('shaders/effects.frag');
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true),
    home: const Booth(),
  ));
}

class Booth extends StatefulWidget {
  const Booth({super.key});
  @override
  State<Booth> createState() => _BoothState();
}

class _BoothState extends State<Booth> with WidgetsBindingObserver {
  CameraController? cam;
  List<CameraDescription> cameras = [];
  int camIndex = 0, effect = 0, count = 0;
  bool grid = true, burst = false, busy = false, flash = false;
  String? error;
  bool videoMode = false;
  VideoRecorder? recorder;
  Timer? timer;
  int seconds = 0;
  final shots = <Uint8List>[];
  final filters = <int, ui.ImageFilter>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    cam?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      final old = cam;
      stopRecord().whenComplete(() => old?.dispose());
      setState(() => cam = null);
    } else if (state == AppLifecycleState.resumed && cam == null) {
      start();
    }
  }

  Future<void> start() async {
    try {
      if (cameras.isEmpty) {
        cameras = await availableCameras();
        final front = cameras.indexWhere(
            (c) => c.lensDirection == CameraLensDirection.front);
        camIndex = front < 0 ? 0 : front;
      }
      final c = CameraController(cameras[camIndex], ResolutionPreset.high,
          enableAudio: false);
      await c.initialize();
      await c.lockCaptureOrientation(DeviceOrientation.portraitUp);
      if (!mounted) return c.dispose();
      setState(() {
        cam = c;
        error = null;
      });
    } catch (e) {
      if (mounted) setState(() => error = 'Kamera açılamadı: $e');
    }
  }

  Future<void> switchCamera() async {
    if (cameras.length < 2) return;
    final old = cam;
    setState(() => cam = null);
    await old?.dispose();
    camIndex = (camIndex + 1) % cameras.length;
    await start();
  }

  Widget preview(int id) {
    final view = CameraPreview(cam!);
    if (id == 0) return view;
    final filter = filters.putIfAbsent(id, () {
      final shader = program.fragmentShader()..setFloat(2, id.toDouble());
      return ui.ImageFilter.shader(shader);
    });
    return ClipRect(child: ImageFiltered(imageFilter: filter, child: view));
  }

  // Çekilen fotoğrafa aynı shader'ı tam çözünürlükte uygular
  Future<Uint8List> render(Uint8List bytes, bool mirror) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final src = (await codec.getNextFrame()).image;
    final w = src.width, h = src.height;

    var rec = ui.PictureRecorder();
    var canvas = Canvas(rec);
    if (mirror) {
      canvas.translate(w.toDouble(), 0);
      canvas.scale(-1, 1);
    }
    canvas.drawImage(src, Offset.zero, Paint());
    var out = await rec.endRecording().toImage(w, h);

    if (effect != 0) {
      final shader = program.fragmentShader()
        ..setFloat(0, w.toDouble())
        ..setFloat(1, h.toDouble())
        ..setFloat(2, effect.toDouble())
        ..setImageSampler(0, out);
      rec = ui.PictureRecorder();
      Canvas(rec).drawRect(
          Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
          Paint()..shader = shader);
      out = await rec.endRecording().toImage(w, h);
    }
    final data = await out.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }

  Future<void> shoot() async {
    if (busy || cam == null) return;
    setState(() => busy = true);
    try {
      for (var i = 0; i < (burst ? 4 : 1); i++) {
        for (var n = i == 0 ? 3 : 1; n > 0; n--) {
          setState(() => count = n);
          await Future.delayed(const Duration(seconds: 1));
        }
        setState(() {
          count = 0;
          flash = true;
        });
        final file = await cam!.takePicture();
        setState(() => flash = false);
        final png = await render(await File(file.path).readAsBytes(),
            cameras[camIndex].lensDirection == CameraLensDirection.front);
        await Gal.putImageBytes(png);
        setState(() => shots.insert(0, png));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Fotoğraf kaydedilemedi: $e')));
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = flash = false;
          count = 0;
        });
      }
    }
  }

  void notify(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> toggleRecord() async {
    if (recorder != null) return stopRecord();
    setState(() => busy = true);
    final r = VideoRecorder(cam!, program, effect);
    try {
      await r.start();
      recorder = r;
      timer = Timer.periodic(
          const Duration(seconds: 1), (_) => setState(() => seconds++));
    } catch (e) {
      await r.mic.dispose();
      notify('Kayıt başlatılamadı: $e');
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> stopRecord() async {
    final r = recorder;
    if (r == null) return;
    timer?.cancel();
    setState(() {
      recorder = null;
      busy = true;
    });
    try {
      await r.stop();
      notify('Video galeriye kaydedildi');
    } catch (e) {
      notify('Video kaydedilemedi: $e');
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          seconds = 0;
        });
      }
    }
  }

  void step(int delta) {
    if (busy || recorder != null) return;
    setState(() => effect = (effect + delta) % names.length);
  }

  // Tek efekt tam ekran: kaydırarak veya oklarla gezilir
  Widget singleView() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragEnd: (details) {
        final speed = details.primaryVelocity ?? 0;
        if (speed != 0) step(speed < 0 ? 1 : -1);
      },
      child: Stack(fit: StackFit.expand, children: [
        Center(child: preview(effect)),
        if (!busy && recorder == null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton.filledTonal(
                tooltip: 'Önceki efekt',
                onPressed: () => step(-1),
                icon: const Icon(Icons.chevron_left, size: 36)),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: IconButton.filledTonal(
                tooltip: 'Sonraki efekt',
                onPressed: () => step(1),
                icon: const Icon(Icons.chevron_right, size: 36)),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Text('${names[effect]}  ${effect + 1}/${names.length}',
                style: const TextStyle(
                    fontSize: 22,
                    shadows: [Shadow(blurRadius: 6, color: Colors.black)])),
          ),
        ],
      ]),
    );
  }

  Widget effectGrid() {
    final ratio = 1 / cam!.value.aspectRatio;
    return PageView(children: [
      for (final page in pages)
        Center(
          child: AspectRatio(
            aspectRatio: ratio,
            child: GridView.count(
              crossAxisCount: 3,
              childAspectRatio: ratio,
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final id in page)
                  GestureDetector(
                    onTap: () => setState(() {
                      effect = id;
                      grid = false;
                    }),
                    child: Stack(fit: StackFit.expand, children: [
                      preview(id),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: Text(names[id],
                            style: const TextStyle(fontSize: 12, shadows: [
                              Shadow(blurRadius: 4, color: Colors.black)
                            ])),
                      ),
                    ]),
                  ),
              ],
            ),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final message = !ui.ImageFilter.isShaderFilterSupported
        ? 'Bu cihaz canlı efektleri desteklemiyor (Impeller gerekli).'
        : error;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: message != null
            ? Center(child: Text(message, textAlign: TextAlign.center))
            : cam == null
                ? const Center(child: CircularProgressIndicator())
                : Column(children: [
                    Expanded(
                      child: Stack(fit: StackFit.expand, children: [
                        grid ? effectGrid() : singleView(),
                        if (count > 0)
                          Center(
                              child: Text('$count',
                                  style: const TextStyle(fontSize: 120))),
                        if (recorder != null)
                          Align(
                            alignment: Alignment.topCenter,
                            child: Text(
                                '● ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
                                style: const TextStyle(
                                    color: Colors.red, fontSize: 22)),
                          ),
                        if (flash) const ColoredBox(color: Colors.white),
                      ]),
                    ),
                    if (shots.isNotEmpty) thumbnails(),
                    controls(),
                  ]),
      ),
    );
  }

  Widget thumbnails() => SizedBox(
        height: 64,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final s in shots)
            GestureDetector(
              onTap: () => showDialog(
                  context: context,
                  builder: (_) => Dialog(
                      child: InteractiveViewer(child: Image.memory(s)))),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Image.memory(s, cacheWidth: 150),
              ),
            ),
        ]),
      );

  Widget controls() => Padding(
        padding: const EdgeInsets.all(12),
        child:
            Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          IconButton(
              tooltip: 'Kamerayı çevir',
              onPressed: busy || recorder != null ? null : switchCamera,
              icon: const Icon(Icons.cameraswitch)),
          IconButton(
              tooltip: '4’lü çekim',
              isSelected: burst,
              onPressed: busy || videoMode ? null : () => setState(() => burst = !burst),
              icon: const Icon(Icons.grid_view)),
          FloatingActionButton.large(
              backgroundColor: const Color(0xFFD9252A),
              foregroundColor: Colors.white,
              shape: const CircleBorder(),
              onPressed: busy || grid
                  ? null
                  : videoMode
                      ? toggleRecord
                      : shoot,
              child: Icon(recorder != null
                  ? Icons.stop
                  : videoMode
                      ? Icons.videocam
                      : Icons.photo_camera)),
          IconButton(
              tooltip: videoMode ? 'Fotoğraf moduna geç' : 'Video moduna geç',
              onPressed: busy || recorder != null
                  ? null
                  : () => setState(() => videoMode = !videoMode),
              icon: Icon(videoMode ? Icons.photo_camera : Icons.videocam)),
          TextButton(
              onPressed: busy || recorder != null
                  ? null
                  : () => setState(() => grid = !grid),
              child: const Text('Efektler')),
        ]),
      );
}
