import 'dart:convert';
import 'dart:io';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image/image.dart' as img_lib;
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import 'face_detector_painter.dart';
import 'utils.dart';

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with SingleTickerProviderStateMixin {
  bool isCameraInitialized = false;
  AppLifecycleListener? appLifecycleListener;
  Interpreter? interpreter;
  List<CameraDescription> cameraDescriptionList = [];
  CameraDescription? selectedCameraDescription;
  CameraController? _cameraController;
  bool _isDetecting = false;
  img_lib.Image? imgLibImage;
  File? showAbleCameraImage;
  File? cropFaceImage;
  File? jsonFile;
  Uint8List? bytes;
  Size? cameraImageSize;
  final FaceDetectorOptions faceDetectorOptions = FaceDetectorOptions(
    enableLandmarks: true,
    enableContours: false,
    enableClassification: true,
  );
  late FaceDetector faceDetector;
  List<Face> faces = [];
  List faceEmb = [];
  dynamic data = {};
  // Puedes ajustar el threshold aquí para probar diferentes valores
  final double threshold =
      0.7; // Prueba valores entre 0.5 y 1.2 según tus resultados
  Map<String, Face> facesData = {};
  final TextEditingController _nameCtrl = TextEditingController();

  late AnimationController _scanController;
  late Animation<double> _scanAnimation;

  // Indica si el rostro está correctamente ubicadova a v
  bool isFaceInOval = false;

  // Variables para detección de parpadeo
  bool blinkDetected = false;
  bool _eyesWereClosed = false;

  @override
  void initState() {
    super.initState();
    loadModel();
    getJsonFile();
    faceDetector = FaceDetector(options: faceDetectorOptions);
    initializeCamera();
    initAppLifeCycleListener();
    // Animación de escaneo
    _scanController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    _scanAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _scanController, curve: Curves.linear),
    );
  }

  @override
  void dispose() {
    super.dispose();
    _cameraController?.stopImageStream();
    _cameraController?.dispose();
    appLifecycleListener?.dispose();
    _nameCtrl.dispose();
    _scanController.dispose();
  }

  // initialize camera
  Future<void> initializeCamera() async {
    WidgetsFlutterBinding.ensureInitialized();
    isCameraInitialized = false;
    if (mounted) {
      setState(() {});
    }
    cameraDescriptionList = await availableCameras();
    // will get camera only if there is not selected camera (for the first time)
    selectedCameraDescription ??= getCamera(CameraLensDirection.front);
    debugPrint(
        "Selected Camera is  : ${selectedCameraDescription?.lensDirection}");
    if (selectedCameraDescription != null) {
      _cameraController =
          CameraController(selectedCameraDescription!, ResolutionPreset.low);
      await _cameraController!.initialize().then((value) {
        cameraImageSize = Size(_cameraController?.value.previewSize?.width ?? 0,
            _cameraController?.value.previewSize?.height ?? 0);
        debugPrint(
            "camera is initialized with dimensions as width : ${cameraImageSize?.width} "
            "and height : ${cameraImageSize?.height}");
        if (!mounted) {
          debugPrint("State object is not in a tree mounted($mounted)");
          return;
        } else {
          setState(() {
            isCameraInitialized = true;
          });
          detectFacesFromCamera();
        }
      }).catchError((Object e) {
        if (e is CameraException) {
          switch (e.code) {
            case "CameraAccessDenied":
              debugPrint("Camera access denied");
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text("Camera access Denied")));
            default:
              debugPrint('Camera exception : ${e.description}');
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text('Camera exception : ${e.description}')));
          }
        } else {
          debugPrint("Exception occurred : ${e.toString()}");
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text("Exception occurred : ${e.toString()}")));
        }
      });
    }
  }

  // handle app state when app state is paused or resumed
  void initAppLifeCycleListener() {
    appLifecycleListener = AppLifecycleListener(
      binding: WidgetsBinding.instance,
      onStateChange: (state) {
        debugPrint('App lifecycle state is updated : ${state.name}');
      },
      onResume: () {
        initializeCamera();
      },
      onPause: () {
        if (_cameraController == null ||
            !_cameraController!.value.isInitialized) {
          return;
        }
        _cameraController!.dispose();
      },
    );
  }

  // Get specific camera based on its lens direction
  CameraDescription getCamera(CameraLensDirection dir) {
    return cameraDescriptionList.firstWhere(
        (CameraDescription cameraDescription) =>
            cameraDescription.lensDirection == dir);
  }

  Future<void> detectFacesFromCamera() async {
    _cameraController?.startImageStream((image) async {
      if (_isDetecting) {
        return;
      }
      _isDetecting = true;
      imgLibImage = await Utils.imageFromCameraImageOnSeparateIsolate(
          image, selectedCameraDescription!.lensDirection);
      if (imgLibImage != null) {
        debugPrint(
            "camera image dimension : width : ${cameraImageSize?.width} ans height : ${cameraImageSize?.height}");
        debugPrint(
            "img lib image dimension : width : ${imgLibImage?.width} and height : ${imgLibImage?.height}");
        if (cameraImageSize?.width != imgLibImage?.width ||
            cameraImageSize?.height != imgLibImage?.height) {
          imgLibImage = img_lib.copyResize(imgLibImage!,
              width: cameraImageSize!.width.toInt(),
              height: cameraImageSize!.height.toInt());
          debugPrint(
              "img lib image updated dimensions : width : ${imgLibImage?.width} : and height : ${imgLibImage?.height}");
        }
        bytes =
            await Utils.uInt8ListFromImgLibImageOnSeparateIsolate(imgLibImage!);
      } else {
        debugPrint("img lib image is null");
      }

      Directory docDir = await getApplicationDocumentsDirectory();
      showAbleCameraImage =
          File('${docDir.path}/${DateTime.now().millisecondsSinceEpoch}');
      showAbleCameraImage!.writeAsBytesSync(bytes!);
      //
      faces = await faceDetector
          .processImage(InputImage.fromFile(showAbleCameraImage!));
      // debugPrint("Faces length is : ${faces.length}");
      // for (var face in faces) {
      //   debugPrint("Face rect is : ${face.boundingBox}");
      // }
      //
      if (faces.isNotEmpty && mounted) {
        Face firstFace = faces.first;

        // Detección de parpadeo
        double leftEye = firstFace.leftEyeOpenProbability ?? -1.0;
        double rightEye = firstFace.rightEyeOpenProbability ?? -1.0;
        //debugPrint('Probabilidad ojos: Izq=$leftEye, Der=$rightEye');
        bool eyesClosed =
            leftEye >= 0 && rightEye >= 0 && leftEye < 0.2 && rightEye < 0.2;
        bool eyesOpen = leftEye > 0.8 && rightEye > 0.8;
        if (!_eyesWereClosed && eyesClosed) {
          _eyesWereClosed = true;
        }
        if (_eyesWereClosed && eyesOpen) {
          blinkDetected = true;
          _eyesWereClosed = false;
          debugPrint('¡Parpadeo detectado!');
        }

        // Verificar si el rostro está dentro del óvalo guía
        final double ovalWidth = cameraImageSize!.width * 0.6;
        final double ovalHeight = cameraImageSize!.height * 0.45;
        final Rect ovalRect = Rect.fromCenter(
          center:
              Offset(cameraImageSize!.width / 2, cameraImageSize!.height / 2),
          width: ovalWidth,
          height: ovalHeight,
        );
        final bool faceInOval = ovalRect.contains(firstFace.boundingBox.center);
        if (faceInOval != isFaceInOval) {
          setState(() {
            isFaceInOval = faceInOval;
          });
        }
        int x, y, w, h;
        x = (firstFace.boundingBox.left).toInt();
        y = (firstFace.boundingBox.top).toInt();
        w = (firstFace.boundingBox.width).toInt();
        h = (firstFace.boundingBox.height).toInt();
        //debugPrint("face crop rect is : $x $y $w $h");

        img_lib.Image cropFace =
            img_lib.copyCrop(imgLibImage!, x: x, y: y, width: w, height: h);
        cropFace = img_lib.copyResizeCropSquare(cropFace, size: 112);
        Uint8List? cropFaceBytes =
            await Utils.uInt8ListFromImgLibImageOnSeparateIsolate(cropFace);
        Directory docDir = await getApplicationDocumentsDirectory();
        cropFaceImage =
            File('${docDir.path}/${DateTime.now().millisecondsSinceEpoch}');
        cropFaceImage!.writeAsBytesSync(cropFaceBytes!);
        await recognize(cropFace);
        // Ajusta el threshold aquí según tus pruebas
        String nameOfRecognizedPerson =
            Utils.compare(faceEmb, data, threshold: threshold);
        facesData.clear();
        facesData[nameOfRecognizedPerson] = firstFace;
      } else {
        facesData.clear();
        if (isFaceInOval) {
          setState(() {
            isFaceInOval = false;
          });
        }
      }
      _isDetecting = false;
      if (mounted) {
        setState(() {});
      }
    });
  }

  Future<void> recognize(img_lib.Image img) async {
    List input = Utils.imageToByteListFloat32(img, 112, 128, 128);
    input = input.reshape([1, 112, 112, 3]);
    // List output = Float32List(1 * 192).reshape([1, 192]);
    List output = Float32List(1 * 128).reshape([1, 128]);
    //debugPrint("output before : $output");

    interpreter?.run(input, output);
    // output = output.reshape([192]);
    output = output.reshape([128]);
    faceEmb = List.from(output);
    // data['kala'] = e1;
    //debugPrint("output after : $output : $faceEmb");
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Face Recognition'),
      ),
      body: !isCameraInitialized
          ? const Center(
              child: CircularProgressIndicator(),
            )
          : Stack(
              children: [
                Positioned.fill(
                  child: CameraPreview(_cameraController!),
                ),
                // Rectángulo guía biométrico para el rostro
                Positioned.fill(
                  child: CustomPaint(
                    painter: FaceRectGuidePainter(),
                  ),
                ),
                Positioned.fill(
                  child: CustomPaint(
                    painter: FaceDetectorPainter(facesData,
                        faces: faces, imageSize: cameraImageSize!),
                  ),
                ),
                if (showAbleCameraImage != null && faces.isNotEmpty)
                  Positioned(
                    top: 50,
                    left: (MediaQuery.of(context).size.width - 100) / 2,
                    child: SizedBox(
                      width: 100,
                      height: 100,
                      // color: Colors.red,
                      child: Image.file(
                        showAbleCameraImage!,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                // Línea de escaneo animada
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: AnimatedBuilder(
                    animation: _scanAnimation,
                    builder: (context, child) {
                      return CustomPaint(
                        painter: ScanLinePainter(
                            animationValue: _scanAnimation.value),
                        child: Container(
                          height: 2,
                          color: Colors.transparent,
                        ),
                      );
                    },
                  ),
                ),
                // Animación de escaneo: línea verde
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _scanAnimation,
                    builder: (context, child) {
                      return CustomPaint(
                        painter: ScanLinePainter(
                          animationValue: _scanAnimation.value,
                        ),
                      );
                    },
                  ),
                ),
                // Óvalo guía para el rostro con color dinámico
                Positioned.fill(
                  child: CustomPaint(
                    painter: OvalGuidePainter(isFaceInOval: isFaceInOval),
                  ),
                ),
                // Mostrar animación GIF de parpadeo si el rostro está detectado y aún no ha parpadeado
                if (isFaceInOval && !blinkDetected)
                  Positioned(
                    bottom: 40,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Column(
                        children: [
                          SizedBox(
                            width: 120,
                            height: 120,
                            child: Image.asset(
                              'assets/blink_animation.gif',
                              fit: BoxFit.contain,
                            ),
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'Por favor, parpadea para continuar',
                            style: TextStyle(fontSize: 18, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                // Cuadros sobre los ojos detectados (con escalado)
                Positioned.fill(
                  child: CustomPaint(
                    painter: EyesGuidePainter(
                      face: faces.isNotEmpty ? faces.first : null,
                      imageSize: cameraImageSize,
                    ),
                  ),
                ),
              ],
            ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FloatingActionButton(
            heroTag: "fab1",
            onPressed: saveFace,
            child: const Icon(Icons.save),
          ),
          const SizedBox(
            height: 10,
          ),
          FloatingActionButton(
            heroTag: "fab2",
            onPressed: _toggleCamera,
            child: Icon(selectedCameraDescription?.lensDirection ==
                    CameraLensDirection.back
                ? Icons.photo_camera_back
                : Icons.camera_front),
          )
        ],
      ),
    );
  }

  Future<void> _toggleCamera() async {
    if (selectedCameraDescription?.lensDirection == CameraLensDirection.back) {
      selectedCameraDescription = getCamera(CameraLensDirection.front);
    } else {
      selectedCameraDescription = getCamera(CameraLensDirection.back);
    }
    await _cameraController?.stopImageStream();
    _cameraController?.dispose();
    initializeCamera();
  }

  Future loadModel() async {
    try {
      final gpuDelegateV2 = GpuDelegateV2(
          options: GpuDelegateOptionsV2(
        isPrecisionLossAllowed: false,
      ));

      var interpreterOptions = InterpreterOptions()..addDelegate(gpuDelegateV2);
      interpreter = await Interpreter.fromAsset(
          'assets/face_recog_model.tflite',
          options: interpreterOptions);
    } on Exception {
      debugPrint('Failed to load model.');
    }
  }

  void getJsonFile() async {
    final tempDir = await getApplicationDocumentsDirectory();
    String embPath = '${tempDir.path}/emb.json';
    jsonFile = File(embPath);
    if (jsonFile!.existsSync())
      data = json.decode(jsonFile!.readAsStringSync());
    debugPrint("data is :: $data");
  }

  void saveFace() async {
    if (cropFaceImage == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("No face is detected at moment")));
      return;
    }
    await showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.file(cropFaceImage!),
              const SizedBox(
                height: 20,
              ),
              TextFormField(
                controller: _nameCtrl,
              ),
              const SizedBox(
                height: 20,
              ),
              ElevatedButton(
                  onPressed: () {
                    data[_nameCtrl.text.trim()] = faceEmb;
                    jsonFile!.writeAsStringSync(json.encode(data));
                    _nameCtrl.clear();
                    getJsonFile();
                    Navigator.pop(context);
                  },
                  child: const Text('Save Face'))
            ],
          ),
        );
      },
    );
  }
}

// Painter para el óvalo guía y oscurecer el resto
class OvalGuidePainter extends CustomPainter {
  final bool isFaceInOval;
  OvalGuidePainter({required this.isFaceInOval});
  @override
  void paint(Canvas canvas, Size size) {
    final Paint overlayPaint = Paint()
      ..color = Colors.black.withOpacity(0.55)
      ..style = PaintingStyle.fill;
    final Paint ovalPaint = Paint()
      ..color = isFaceInOval
          ? Colors.green.withOpacity(0.7)
          : Colors.white.withOpacity(0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;

    // Definir el rectángulo del óvalo centrado
    final double ovalWidth = size.width * 0.6;
    final double ovalHeight = size.height * 0.45;
    final Rect ovalRect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: ovalWidth,
      height: ovalHeight,
    );

    // Oscurecer todo
    canvas.drawRect(Offset.zero & size, overlayPaint);
    // Crear un Path con el óvalo y recortar la zona del rostro
    Path ovalPath = Path()..addOval(ovalRect);
    canvas.saveLayer(Offset.zero & size, Paint());
    // Limpiar la zona del óvalo (rostro)
    canvas.drawPath(ovalPath, Paint()..blendMode = BlendMode.clear);
    canvas.restore();
    // Dibujar el borde del óvalo
    canvas.drawOval(ovalRect, ovalPaint);

    // Opcional: dibujar una sugerencia de barbilla y frente (simple)
    final Paint faceLinePaint = Paint()
      ..color = Colors.white.withOpacity(0.3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    // Barbilla (curva inferior)
    canvas.drawArc(ovalRect, 0.15 * 3.14, 0.7 * 3.14, false, faceLinePaint);
    // Frente (curva superior)
    canvas.drawArc(ovalRect, 1.15 * 3.14, 0.7 * 3.14, false, faceLinePaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// Painter para el rectángulo guía estilo biométrico
class FaceRectGuidePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final Paint overlayPaint = Paint()
      ..color = Colors.black.withOpacity(0.55)
      ..style = PaintingStyle.fill;
    final Paint rectPaint = Paint()
      ..color = Colors.white.withOpacity(0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    final Paint cornerPaint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8;

    // Definir el rectángulo de captura centrado
    final double rectWidth = size.width * 0.65;
    final double rectHeight = size.height * 0.48;
    final double borderRadius = 32.0;
    final Rect rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: rectWidth,
      height: rectHeight,
    );

    // Crear path de toda la pantalla
    Path screenPath = Path()..addRect(Offset.zero & size);
    // Crear path del rectángulo biométrico
    Path rectPath = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(borderRadius)));
    // Restar el rectángulo biométrico al fondo oscuro
    Path overlay = Path.combine(PathOperation.difference, screenPath, rectPath);
    canvas.drawPath(overlay, overlayPaint);
    // Dibujar el borde del rectángulo
    canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(borderRadius)),
        rectPaint);

    // Bordes negros integrados con el radio
    double arcSweep = 1.5708; // 90 grados en radianes
    double arcRadius = borderRadius;
    double lineLength = 32;
    // Esquinas superiores
    // Superior izquierda
    canvas.drawArc(
        Rect.fromCircle(
            center: rect.topLeft + Offset(arcRadius, arcRadius),
            radius: arcRadius),
        3.1416,
        arcSweep,
        false,
        cornerPaint);
    // canvas.drawLine(rect.topLeft + Offset(arcRadius, 0),
    //     rect.topLeft + Offset(arcRadius + lineLength, 0), cornerPaint);
    // canvas.drawLine(rect.topLeft + Offset(0, arcRadius),
    //     rect.topLeft + Offset(0, arcRadius + lineLength), cornerPaint);
    // Superior derecha
    canvas.drawArc(
        Rect.fromCircle(
            center: rect.topRight + Offset(-arcRadius, arcRadius),
            radius: arcRadius),
        -1.5708,
        arcSweep,
        false,
        cornerPaint);
    // canvas.drawLine(rect.topRight + Offset(-arcRadius, 0),
    //     rect.topRight + Offset(-arcRadius - lineLength, 0), cornerPaint);
    // canvas.drawLine(rect.topRight + Offset(0, arcRadius),
    //     rect.topRight + Offset(0, arcRadius + lineLength), cornerPaint);

    // Esquinas inferiores
    // Inferior izquierda
    canvas.drawArc(
        Rect.fromCircle(
            center: rect.bottomLeft + Offset(arcRadius, -arcRadius),
            radius: arcRadius),
        1.5708,
        arcSweep,
        false,
        cornerPaint);
    // canvas.drawLine(rect.bottomLeft + Offset(arcRadius, 0),
    //     rect.bottomLeft + Offset(arcRadius + lineLength, 0), cornerPaint);
    // canvas.drawLine(rect.bottomLeft + Offset(0, -arcRadius),
    //     rect.bottomLeft + Offset(0, -arcRadius - lineLength), cornerPaint);
    // Inferior derecha
    canvas.drawArc(
        Rect.fromCircle(
            center: rect.bottomRight + Offset(-arcRadius, -arcRadius),
            radius: arcRadius),
        0.0,
        arcSweep,
        false,
        cornerPaint);
    // canvas.drawLine(rect.bottomRight + Offset(-arcRadius, 0),
    //     rect.bottomRight + Offset(-arcRadius - lineLength, 0), cornerPaint);
    // canvas.drawLine(rect.bottomRight + Offset(0, -arcRadius),
    //     rect.bottomRight + Offset(0, -arcRadius - lineLength), cornerPaint);

    // Líneas guía para ubicación del rostro
    final Paint guidePaint = Paint()
      ..color = Colors.red
      ..strokeWidth = 2;

    // Óvalo guía transparente y borde fino
    final double ovalGuideWidth = rectWidth * 0.85;
    final double ovalGuideHeight = rectHeight * 0.95;
    final Rect ovalGuideRect = Rect.fromCenter(
      center: Offset(size.width / 2, rect.top + rectHeight / 2),
      width: ovalGuideWidth,
      height: ovalGuideHeight,
    );

    // final Paint ovalGuidePaint = Paint()
    //   ..color = Colors.red.withOpacity(0.7)
    //   ..style = PaintingStyle.stroke
    //   ..strokeWidth = 2;
    // canvas.drawOval(ovalGuideRect, ovalGuidePaint);

    // Línea vertical central
    canvas.drawLine(
      Offset(size.width / 2, rect.top + 20),
      Offset(size.width / 2, rect.bottom - 20),
      guidePaint,
    );

    // Líneas horizontales (superior e inferior del óvalo)
    final double ovalTopY = ovalGuideRect.top - 20;
    final double ovalBottomY = ovalGuideRect.bottom + 20;
    canvas.drawLine(
      Offset(0, ovalTopY),
      Offset(size.width, ovalTopY),
      guidePaint,
    );
    canvas.drawLine(
      Offset(0, ovalBottomY),
      Offset(size.width, ovalBottomY),
      guidePaint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// Painter para la línea de escaneo animada
class ScanLinePainter extends CustomPainter {
  final double animationValue;
  ScanLinePainter({required this.animationValue});

  @override
  void paint(Canvas canvas, Size size) {
    // Usar el mismo óvalo guía que FaceRectGuidePainter
    final double rectWidth = size.width * 0.65;
    final double rectHeight = size.height * 0.48;
    final double ovalGuideWidth = rectWidth * 0.85;
    final double ovalGuideHeight = rectHeight * 0.95;
    final Rect ovalGuideRect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: ovalGuideWidth,
      height: ovalGuideHeight,
    );

    // Calcular la posición Y de la línea verde
    final double scanY =
        ovalGuideRect.top + animationValue * ovalGuideRect.height;
    final Paint scanPaint = Paint()
      ..color = Colors.greenAccent
      ..strokeWidth = 4;

    // Dibujar la línea verde sobre el óvalo
    canvas.drawLine(
      Offset(ovalGuideRect.left, scanY),
      Offset(ovalGuideRect.right, scanY),
      scanPaint,
    );
  }

  @override
  bool shouldRepaint(covariant ScanLinePainter oldDelegate) {
    return oldDelegate.animationValue != animationValue;
  }
}

// Painter para los guías de los ojos
class EyesGuidePainter extends CustomPainter {
  final Face? face;
  final Size? imageSize;
  EyesGuidePainter({this.face, this.imageSize});

  @override
  void paint(Canvas canvas, Size size) {
    if (face == null || imageSize == null) return;
    final Paint eyePaint = Paint()
      ..color = Colors.blueAccent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    // Escalado de coordenadas
    double scaleX = size.width / imageSize!.width;
    double scaleY = size.height / imageSize!.height;
    final leftEye = face!.landmarks[FaceLandmarkType.leftEye]?.position;
    final rightEye = face!.landmarks[FaceLandmarkType.rightEye]?.position;
    if (leftEye != null) {
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(leftEye.x * scaleX, leftEye.y * scaleY),
          width: 32.0,
          height: 18.0,
        ),
        eyePaint,
      );
    }
    if (rightEye != null) {
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(rightEye.x * scaleX, rightEye.y * scaleY),
          width: 32.0,
          height: 18.0,
        ),
        eyePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant EyesGuidePainter oldDelegate) {
    return oldDelegate.face != face || oldDelegate.imageSize != imageSize;
  }
}
