import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:google_mlkit_commons/google_mlkit_commons.dart';

class GloryCameraScreen extends StatefulWidget {
  const GloryCameraScreen({super.key});

  @override
  State<GloryCameraScreen> createState() => _GloryCameraScreenState();
}

class _GloryCameraScreenState extends State<GloryCameraScreen> {
  CameraController? _controller;
  late FaceDetector _faceDetector;
  bool _isDetecting = false;
  List<Face> _faces = [];
  int _selectedFilter = 0;
  final List<String> _filterAssets = [
    'assets/filters/sunglasses.png',
    'assets/filters/dog_ears.png',
    'assets/filters/flower_crown.png',
  ];
  final List<String> _filterNames = ['Sunglasses', 'Dog Ears', 'Flower Crown'];

  @override
  void initState() {
    super.initState();
    _initCamera();
    _faceDetector = FaceDetector(
      options: FaceDetectorOptions(enableContours: true, enableLandmarks: true),
    );
  }

  Future<void> _initCamera() async {
    final cameras = await availableCameras();
    _controller = CameraController(cameras[1], ResolutionPreset.medium);
    await _controller!.initialize();
    _controller!.startImageStream((CameraImage image) async {
      if (_isDetecting) return;
      _isDetecting = true;
      final WriteBuffer allBytes = WriteBuffer();
      for (final Plane plane in image.planes) {
        allBytes.putUint8List(plane.bytes);
      }
      final bytes = allBytes.done().buffer.asUint8List();
      final Size imageSize = Size(
        image.width.toDouble(),
        image.height.toDouble(),
      );
      final InputImageRotation imageRotation =
          InputImageRotationValue.fromRawValue(
            _controller!.description.sensorOrientation,
          ) ??
          InputImageRotation.rotation0deg;
      final InputImageFormat inputImageFormat =
          InputImageFormatValue.fromRawValue(image.format.raw) ??
          InputImageFormat.nv21;
      final inputImage = InputImage.fromBytes(
        bytes: bytes,
        metadata: InputImageMetadata(
          size: imageSize,
          rotation: imageRotation,
          format: inputImageFormat,
          bytesPerRow: image.planes.first.bytesPerRow,
        ),
      );

      final faces = await _faceDetector.processImage(inputImage);
      setState(() {
        _faces = faces;
      });
      _isDetecting = false;
    });
    setState(() {});
  }

  @override
  void dispose() {
    _controller?.dispose();
    _faceDetector.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_controller == null || !_controller!.value.isInitialized) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          CameraPreview(_controller!),
          ..._faces.map((face) {
            final boundingBox = face.boundingBox;
            return Positioned(
              left: boundingBox.left,
              top: boundingBox.top,
              width: boundingBox.width,
              height: boundingBox.height / 2,
              child: Image.asset(
                _filterAssets[_selectedFilter],
                fit: BoxFit.contain,
              ),
            );
          }),
          Positioned(
            bottom: 120,
            left: 0,
            right: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(_filterAssets.length, (i) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: ChoiceChip(
                    label: Text(_filterNames[i]),
                    selected: _selectedFilter == i,
                    onSelected: (_) => setState(() => _selectedFilter = i),
                  ),
                );
              }),
            ),
          ),
          Positioned(
            bottom: 40,
            left: 0,
            right: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FloatingActionButton(
                  heroTag: 'capture',
                  backgroundColor: Colors.white,
                  child: const Icon(Icons.camera, color: Colors.black),
                  onPressed: () async {
                    // Implement capture logic here
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
