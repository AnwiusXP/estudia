// lib/screens/generar_actividades.dart  (o donde tengas este widget)
import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../services/activities_service.dart';
import '../services/notification_service.dart';

class GenerarActividadScreen extends StatefulWidget {
  const GenerarActividadScreen({super.key});

  @override
  State<GenerarActividadScreen> createState() => _GenerarActividadScreenState();
}

class _GenerarActividadScreenState extends State<GenerarActividadScreen> {
  final TextEditingController _titleController = TextEditingController();
  String? _intensidad;

  // Archivo (generales)
  File? _pickedFile;
  Uint8List? _pickedFileBytes;
  String? _pickedFileName;

  // Imagen (galería)
  XFile? _pickedImage;
  Uint8List? _pickedImageBytes; // para web/preview seguro

  // Contadores
  int _uploadedFilesCount = 0;
  int _uploadedImagesCount = 0;

  // Info de subidas (para reutilizar en "Crear")
  Map<String, dynamic>? _uploadedFileInfo;
  Map<String, dynamic>? _uploadedImageInfo;

  final ImagePicker _imagePicker = ImagePicker();
  bool _isUploadingFile = false;
  bool _isUploadingImage = false;

  // ---------- CONFIG BASE ----------
  static const String _proxyOverride =
      String.fromEnvironment('PROXY_BASE_URL', defaultValue: '');

  Uri get _baseUri {
    if (_proxyOverride.isNotEmpty) {
      return Uri.parse(_proxyOverride);
    }
    if (kIsWeb) return Uri.parse('http://localhost:3000');
    if (Platform.isAndroid) return Uri.parse('http://10.0.2.2:3000');
    return Uri.parse('http://localhost:3000');
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  // -------------------- Helpers UI/Net --------------------
  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  String _joinUrl(Uri base, String partial) {
    final b = base.toString().replaceAll(RegExp(r'\/$'), '');
    if (partial.startsWith('/')) return '$b$partial';
    return '$b/$partial';
  }

  /// Devuelve URL absoluta si el server respondió con una ruta relativa
  String _absUrl(String urlOrPath) {
    if (urlOrPath.startsWith('http://') || urlOrPath.startsWith('https://')) {
      return urlOrPath;
    }
    return _joinUrl(_baseUri, urlOrPath);
  }

  Future<({String? error, String? docId})> _saveActivitiesInCloud({
    required String title,
    required List<Map<String, dynamic>> activities,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return (error: 'Debes iniciar sesión para guardar tus actividades.', docId: null);
    }
    try {
      final docRef = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('activities')
          .add({
        'title': title,
        'intensity': _intensidad ?? 'media',
        'createdAt': FieldValue.serverTimestamp(),
        'createdAtLocal': Timestamp.fromDate(DateTime.now()),
        'completedAt': null,
        'activities': activities,
      });
      return (error: null, docId: docRef.id);
    } catch (e) {
      return (error: e.toString(), docId: null);
    }
  }

  // -------------------- Upload --------------------
  Future<Map<String, dynamic>?> uploadFileToProxy(
    Uri base, {
    File? file,
    Uint8List? bytes,
    String? filename,
  }) async {
    try {
      final uri = base.replace(path: '/upload');
      final request = http.MultipartRequest('POST', uri);

      if (file != null) {
        final stream = http.ByteStream(file.openRead());
        final length = await file.length();
        final multipartFile = http.MultipartFile(
          'files', // el server acepta 'files' y 'file' (singular)
          stream,
          length,
          filename: filename ?? file.path.split(Platform.pathSeparator).last,
        );
        request.files.add(multipartFile);
      } else if (bytes != null && filename != null) {
        final multipartFile = http.MultipartFile.fromBytes(
          'files',
          bytes,
          filename: filename,
        );
        request.files.add(multipartFile);
      } else {
        return null;
      }

      final streamedResp = await request.send().timeout(
        const Duration(seconds: 30),
      );
      final respStr = await streamedResp.stream.bytesToString();

      if (streamedResp.statusCode == 200) {
        final j = jsonDecode(respStr);
        if (j is Map && j['files'] is List && (j['files'] as List).isNotEmpty) {
          return (j['files'][0] as Map).cast<String, dynamic>();
        }
      }
      debugPrint('Upload failed ${streamedResp.statusCode}: $respStr');
      return null;
    } catch (e, st) {
      debugPrint('Upload exception: $e\n$st');
      return null;
    }
  }

  /// Chequeo rápido al servidor (útil para mensajes claros)
  Future<bool> pingServer() async {
    try {
      final uri = _baseUri.replace(path: '/health');
      final resp = await http.get(uri).timeout(const Duration(seconds: 5));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Guarda bytes temporalmente y limpia >24h
  Future<File> persistTempBytes(String filename, Uint8List bytes) async {
    final dir = await getTemporaryDirectory();
    try {
      final now = DateTime.now();
      for (final f in dir.listSync()) {
        if (f is File) {
          final stat = await f.stat();
          if (now.difference(stat.modified) > const Duration(hours: 24)) {
            await f.delete();
          }
        }
      }
    } catch (_) {}

    final safeName = filename.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final file = File('${dir.path}/$safeName');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Subida + persistencia local + actualización de contadores
  Future<Map<String, dynamic>?> uploadAndPersist({
    required String kind, // 'file' | 'image'
    File? file,
    Uint8List? bytes,
    String? filename,
  }) async {
    final isImage = kind == 'image';
    Null setBusy(bool v) {
      if (!mounted) return;
      setState(() {
        if (isImage) {
          _isUploadingImage = v;
        } else {
          _isUploadingFile = v;
        }
      });
    }

    setBusy(true);

    // persistencia local si aplica
    File? local;
    try {
      if (file != null) {
        local = file;
      } else if (bytes != null && filename != null && !kIsWeb) {
        local = await persistTempBytes(filename, bytes);
      }
    } catch (_) {}

    // subir
    Map<String, dynamic>? uploaded;
    try {
      uploaded = await uploadFileToProxy(
        _baseUri,
        file: local,
        bytes: file == null ? bytes : null,
        filename: filename,
      );
    } catch (_) {}

    setBusy(false);

    if (!mounted) return uploaded;

    if (uploaded != null) {
      setState(() {
        if (isImage) {
          _uploadedImageInfo = uploaded;
          _uploadedImagesCount = 1;
        } else {
          _uploadedFileInfo = uploaded;
          _uploadedFilesCount = 1;
        }
      });
      _snack(
        isImage
            ? 'Imagen subida correctamente'
            : 'Archivo subido correctamente',
      );
    } else {
      final serverUp = await pingServer();
      String reason =
          'No se pudo subir ${isImage ? 'la imagen' : 'el archivo'}.';
      if (!serverUp) {
        reason += ' El servidor no responde en ${_baseUri.toString()}.';
      } else {
        reason += ' Revisa que /upload acepte el campo "files" (multipart).';
      }
      _snack(reason);
    }

    return uploaded;
  }

  // -------------------- UI --------------------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        title: Image.asset('assets/images/estudia.png', height: 120),
        iconTheme: const IconThemeData(color: Colors.black),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            const Text(
              'Nombre de Tema',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _titleController,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
              ),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _LargeIconButton(
                  icon: Icons.upload_outlined,
                  label: '',
                  busy: _isUploadingFile,
                  onTap: () async {
                    try {
                      final result = await FilePicker.platform.pickFiles(
                        withData: true,
                      );
                      if (result == null || result.files.isEmpty) return;

                      final pf = result.files.single;
                      setState(() {
                        _uploadedFilesCount = 0;
                        _uploadedFileInfo = null;
                      });

                      if (kIsWeb) {
                        if (pf.bytes == null) {
                          _snack('No se pudieron leer los bytes del archivo.');
                          return;
                        }
                        setState(() {
                          _pickedFile = null;
                          _pickedFileBytes = pf.bytes;
                          _pickedFileName = pf.name;
                        });
                        await uploadAndPersist(
                          kind: 'file',
                          bytes: pf.bytes,
                          filename: pf.name,
                        );
                      } else {
                        if (pf.bytes != null) {
                          final tmp = File(
                            '${Directory.systemTemp.path}${Platform.pathSeparator}${pf.name}',
                          );
                          await tmp.writeAsBytes(pf.bytes!);
                          if (!mounted) return;
                          setState(() {
                            _pickedFile = tmp;
                            _pickedFileBytes = pf.bytes;
                            _pickedFileName = pf.name;
                          });
                          await uploadAndPersist(
                            kind: 'file',
                            file: _pickedFile,
                            bytes: _pickedFileBytes,
                            filename: _pickedFileName,
                          );
                        } else if (pf.readStream != null) {
                          try {
                            final tmp = File(
                              '${Directory.systemTemp.path}${Platform.pathSeparator}${pf.name}',
                            );
                            final sink = tmp.openWrite();
                            await for (final chunk in pf.readStream!) {
                              sink.add(chunk);
                            }
                            await sink.close();
                            if (!mounted) return;
                            setState(() {
                              _pickedFile = tmp;
                              _pickedFileName = pf.name;
                            });
                            await uploadAndPersist(
                              kind: 'file',
                              file: _pickedFile,
                              filename: _pickedFile!.path
                                  .split(Platform.pathSeparator)
                                  .last,
                            );
                          } catch (_) {
                            _snack(
                              'No se pudo leer el archivo desde el proveedor.',
                            );
                          }
                        } else if (pf.path != null) {
                          final p = pf.path!;
                          if (p.startsWith('content://')) {
                            _snack(
                              'El archivo proviene de content://; si falla, copia al almacenamiento local.',
                            );
                          } else {
                            try {
                              setState(() {
                                _pickedFile = File(p);
                              });
                              await uploadAndPersist(
                                kind: 'file',
                                file: _pickedFile,
                                filename: _pickedFile!.path
                                    .split(Platform.pathSeparator)
                                    .last,
                              );
                            } on UnsupportedError {
                              _snack(
                                'No se puede acceder a este path directamente.',
                              );
                            }
                          }
                        }
                      }
                    } catch (e, st) {
                      debugPrint('Error al seleccionar archivo: $e\n$st');
                      _snack(
                        'Error al seleccionar archivo: ${e.toString().split("\n").first}',
                      );
                    }
                  },
                ),
                _LargeIconButton(
                  icon: Icons.image_outlined,
                  label: '',
                  busy: _isUploadingImage,
                  onTap: () async {
                    try {
                      final XFile? image = await _imagePicker.pickImage(
                        source: ImageSource.gallery,
                        maxWidth: 1200,
                      );
                      if (image == null) return;

                      Uint8List? imgBytes;
                      try {
                        imgBytes = await image.readAsBytes();
                      } catch (_) {}

                      setState(() {
                        _pickedImage = image;
                        _pickedImageBytes = imgBytes;
                        _uploadedImagesCount = 0;
                        _uploadedImageInfo = null;
                      });

                      await uploadAndPersist(
                        kind: 'image',
                        bytes: imgBytes,
                        filename: image.name,
                      );
                    } catch (e, st) {
                      debugPrint('Error al seleccionar imagen: $e\n$st');
                      _snack(
                        'Error al seleccionar imagen: ${e.toString().split("\n").first}',
                      );
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Preview
            if (_pickedImageBytes != null)
              Center(child: Image.memory(_pickedImageBytes!, height: 120))
            else if (!kIsWeb && _pickedImage != null)
              Center(child: Image.file(File(_pickedImage!.path), height: 120))
            else if (_pickedFile != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8.0),
                child: Text(
                  'Archivo: ${_pickedFile!.path.split(Platform.pathSeparator).last}',
                ),
              ),

            const SizedBox(height: 16),
            const Text('Intensidad de Estudio'),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _intensidad, // <- antes estaba 'value'
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                isDense: true,
              ),
              hint: const Text('Value'),
              items: const [
                DropdownMenuItem(value: 'baja', child: Text('Baja')),
                DropdownMenuItem(value: 'media', child: Text('Media')),
                DropdownMenuItem(value: 'alta', child: Text('Alta')),
              ],
              onChanged: (v) => setState(() => _intensidad = v),
            ),
            const SizedBox(height: 24),

            SizedBox(
              height: 40,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.black,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                onPressed: () async {
                  final title = _titleController.text.trim();
                  if (title.isEmpty) {
                    _snack('El nombre del tema es requerido');
                    return;
                  }

                  // 1) Construir payload de archivos/imagenes, reutilizando lo ya subido
                  final filesPayload = <Map<String, dynamic>>[];
                  final imagesPayload = <Map<String, dynamic>>[];

                  if (_uploadedFileInfo != null) {
                    filesPayload.add({
                      'name': _uploadedFileInfo!['originalName'],
                      'url': _absUrl(_uploadedFileInfo!['url']),
                    });
                  }
                  if (_uploadedImageInfo != null) {
                    imagesPayload.add({
                      'name': _uploadedImageInfo!['originalName'],
                      'url': _absUrl(_uploadedImageInfo!['url']),
                    });
                  }

                  // 2) Si no hay info previa pero hay selecciones locales, intenta subir AQUÍ una sola vez
                  try {
                    if (filesPayload.isEmpty &&
                        ((_pickedFile != null) ||
                            (_pickedFileBytes != null &&
                                _pickedFileName != null))) {
                      final up = await uploadFileToProxy(
                        _baseUri,
                        file: _pickedFile,
                        bytes: _pickedFileBytes,
                        filename:
                            _pickedFileName ??
                            (_pickedFile != null
                                ? _pickedFile!.path
                                      .split(Platform.pathSeparator)
                                      .last
                                : 'archivo.bin'),
                      );
                      if (up != null) {
                        filesPayload.add({
                          'name': up['originalName'],
                          'url': _absUrl(up['url']),
                        });
                        setState(() {
                          _uploadedFileInfo = up;
                          _uploadedFilesCount = 1;
                        });
                      }
                    }

                    if (imagesPayload.isEmpty && _pickedImageBytes != null) {
                      final upImg = await uploadFileToProxy(
                        _baseUri,
                        bytes: _pickedImageBytes,
                        filename: _pickedImage?.name ?? 'imagen.png',
                      );
                      if (upImg != null) {
                        imagesPayload.add({
                          'name': upImg['originalName'],
                          'url': _absUrl(upImg['url']),
                        });
                        setState(() {
                          _uploadedImageInfo = upImg;
                          _uploadedImagesCount = 1;
                        });
                      }
                    }
                  } catch (e) {
                    debugPrint('Upload error en Crear: $e');
                  }

                  // 3) Payload final para /generate-code
                  final payload = {
                    'title': title,
                    'files': filesPayload.isEmpty
                        ? [
                            if (_pickedFileName != null)
                              {'name': _pickedFileName},
                          ]
                        : filesPayload,
                    'images': imagesPayload.isEmpty
                        ? [
                            if (_pickedImage != null)
                              {'name': _pickedImage!.name},
                          ]
                        : imagesPayload,
                    'intensidad': _intensidad ?? 'media',
                    'temperature': 0.2,
                  };

                  // 4) Loading
                  showDialog(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) =>
                        const Center(child: CircularProgressIndicator()),
                  );

                  // 5) Llamar SOLO al servicio (sin http.post manual)
                  final svc = ActivitiesService(baseUri: _baseUri);
                  final res = await svc.generateActivities(payload);

                  if (!mounted) return;
                  Navigator.of(context, rootNavigator: true).pop(); // hide loading

                  // 6) Preparar lista final con fallback
                  final activities = res.ok && res.activities.isNotEmpty
                      ? res.activities
                      : <Map<String, dynamic>>[
                          {
                            'id': 'act-1',
                            'title': title,
                            'intensity': _intensidad ?? 'media',
                            'canvas': {
                              'instructions':
                                  res.rawText ??
                                  res.error ??
                                  'No se generaron actividades',
                            },
                          }
                        ];

                  final saveResult = await _saveActivitiesInCloud(
                    title: title,
                    activities: activities,
                  );
                  if (saveResult.error != null) {
                    _snack('No se guard� en la nube: ${saveResult.error}');
                  } else {
                    final activityId = saveResult.docId!;
                    await NotificationService.instance.scheduleDailyPendingActivityReminder(
                      activityId: activityId,
                      title: title,
                      startFrom: DateTime.now(),
                    );
                    _snack('Actividades guardadas en tu cuenta.');
                  }

                  if (!mounted) return;
                  Navigator.of(context)
                      .pushNamedAndRemoveUntil('/menu', (route) => false);
                },
                child: const Text('Crear'),
              ),
            ),

            const SizedBox(height: 12),

            // Resumen de subida
            Card(
              color: Colors.grey[50],
              margin: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12.0,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _isUploadingFile
                          ? 'Archivos: subiendo...'
                          : 'Archivos subidos: $_uploadedFilesCount',
                    ),
                    Text(
                      _isUploadingImage
                          ? 'Imágenes: subiendo...'
                          : 'Imágenes subidas: $_uploadedImagesCount',
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LargeIconButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool busy;

  const _LargeIconButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.busy = false,
  });

  @override
  State<_LargeIconButton> createState() => _LargeIconButtonState();
}

class _LargeIconButtonState extends State<_LargeIconButton> {
  bool hovering = false;

  void onEnter(PointerEvent _) => setState(() => hovering = true);
  void onExit(PointerEvent _) => setState(() => hovering = false);

  @override
  Widget build(BuildContext context) {
    final borderColor = hovering ? Colors.blueAccent : Colors.black;
    final bg = hovering
      ? Colors.blue.withOpacity(0.06)
      : Colors.transparent;
    return MouseRegion(
      cursor: widget.busy ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: widget.busy ? null : onEnter,
      onExit: widget.busy ? null : onExit,
      child: GestureDetector(
        onTap: widget.busy ? null : widget.onTap,
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeInOut,
              decoration: BoxDecoration(
                color: bg,
                border: Border.all(color: borderColor, width: 2),
                borderRadius: BorderRadius.circular(12),
                boxShadow: hovering
                    ? [
                        const BoxShadow(
                          color: Colors.black12,
                          blurRadius: 6,
                          offset: Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: 52,
                height: 52,
                child: Center(
                  child: widget.busy
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          widget.icon,
                          size: 48,
                          color: hovering ? Colors.blueAccent : Colors.black,
                        ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(widget.label),
          ],
        ),
      ),
    );
  }
}




