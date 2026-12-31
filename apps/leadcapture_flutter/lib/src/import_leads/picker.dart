import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' as ip;
import 'api.dart';

abstract interface class ImportFilePicker {
  bool get cameraAvailable;
  Future<List<ImportFile>> select(ImportSource source);
  Future<List<ImportFile>> recoverPhoto();
}

class PlatformImportFilePicker implements ImportFilePicker {
  PlatformImportFilePicker({ip.ImagePicker? camera})
    : _camera = camera ?? ip.ImagePicker();
  final ip.ImagePicker _camera;
  @override
  bool get cameraAvailable =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  static const _sheets = fs.XTypeGroup(
    label: 'Planilhas',
    extensions: ['csv', 'xls', 'xlsx', 'xlsm'],
    mimeTypes: [
      'text/csv',
      'application/vnd.ms-excel',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/vnd.ms-excel.sheet.macroEnabled.12',
    ],
    uniformTypeIdentifiers: [
      'public.comma-separated-values-text',
      'com.microsoft.excel.xls',
      'org.openxmlformats.spreadsheetml.sheet',
      'org.openxmlformats.spreadsheetml.sheet.macroenabled',
    ],
  );
  static const _documents = fs.XTypeGroup(
    label: 'Imagens e PDF',
    extensions: ['jpg', 'jpeg', 'png', 'webp', 'gif', 'pdf', 'heic', 'heif'],
    mimeTypes: [
      'image/jpeg',
      'image/png',
      'image/webp',
      'image/gif',
      'application/pdf',
      'image/heic',
      'image/heif',
    ],
    uniformTypeIdentifiers: [
      'public.jpeg',
      'public.png',
      'org.webmproject.webp',
      'com.compuserve.gif',
      'com.adobe.pdf',
      'public.heic',
      'public.heif',
    ],
  );
  Future<ImportFile> _file(fs.XFile f) async => ImportFile(
    name: f.name,
    size: await f.length(),
    mimeType: f.mimeType ?? '',
    read: f.readAsBytes,
  );
  @override
  Future<List<ImportFile>> select(ImportSource source) async {
    if (source == ImportSource.camera) {
      if (!cameraAvailable) return [];
      final file = await _camera.pickImage(
        source: ip.ImageSource.camera,
        preferredCameraDevice: ip.CameraDevice.rear,
        imageQuality: 85,
        maxWidth: 2000,
        maxHeight: 2000,
        requestFullMetadata: false,
      );
      return file == null ? [] : [await _file(file)];
    }
    if (source == ImportSource.sheet) {
      final file = await fs.openFile(acceptedTypeGroups: [_sheets]);
      return file == null ? [] : [await _file(file)];
    }
    if (source == ImportSource.documents) {
      final files = await fs.openFiles(acceptedTypeGroups: [_documents]);
      return Future.wait(files.take(maxImportFiles + 1).map(_file));
    }
    return [];
  }

  @override
  Future<List<ImportFile>> recoverPhoto() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return [];
    final recovered = await _camera.retrieveLostData();
    if (recovered.exception != null) throw recovered.exception!;
    return Future.wait(
      (recovered.files ?? []).take(maxImportFiles + 1).map(_file),
    );
  }
}
