import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:eshokfix_mobile/data/bsdiff40_applier.dart';
import 'package:flutter_test/flutter_test.dart';

void _addOffset(BytesBuilder builder, int value) {
  var remaining = value.abs();
  final bytes = Uint8List(8);
  for (var i = 0; i < 8; i++) {
    bytes[i] = remaining & 0xff;
    remaining >>= 8;
  }
  if (value < 0) bytes[7] |= 0x80;
  builder.add(bytes);
}

Uint8List _buildPatch() {
  final controls = BytesBuilder();
  _addOffset(controls, 3);
  _addOffset(controls, 2);
  _addOffset(controls, 0);
  _addOffset(controls, 3);
  _addOffset(controls, 1);
  _addOffset(controls, 0);

  final compressedControls = BZip2Encoder().encodeBytes(controls.toBytes());
  final compressedDiff = BZip2Encoder().encodeBytes(List<int>.filled(6, 0));
  final compressedExtra = BZip2Encoder().encodeBytes(utf8.encode('XY!'));

  final patch = BytesBuilder();
  patch.add(utf8.encode('BSDIFF40'));
  _addOffset(patch, compressedControls.length);
  _addOffset(patch, compressedDiff.length);
  _addOffset(patch, 9);
  patch.add(compressedControls);
  patch.add(compressedDiff);
  patch.add(compressedExtra);
  return patch.toBytes();
}

void main() {
  test('reconstructs an APK stream from BSDIFF40 diff and extra blocks', () async {
    final directory = await Directory.systemTemp.createTemp('eshok-bsdiff-test-');
    final oldFile = File('\${directory.path}/old.apk');
    final patchFile = File('\${directory.path}/update.bsdiff');
    final newFile = File('\${directory.path}/new.apk');
    try {
      await oldFile.writeAsString('abcdef');
      await patchFile.writeAsBytes(_buildPatch());

      await Bsdiff40Applier.apply(
        oldFile: oldFile,
        patchFile: patchFile,
        outputFile: newFile,
      );

      expect(await newFile.readAsString(), 'abcXYdef!');
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('rejects a patch with an invalid BSDIFF40 signature', () async {
    final directory = await Directory.systemTemp.createTemp('eshok-bsdiff-invalid-');
    final oldFile = File(directory.path + '/old.apk');
    final patchFile = File('\${directory.path}/bad.bsdiff');
    final outputFile = File(directory.path + '/new.apk');
    try {
      await oldFile.writeAsString('old');
      await patchFile.writeAsBytes(List<int>.filled(32, 0));

      await expectLater(
        Bsdiff40Applier.apply(
          oldFile: oldFile,
          patchFile: patchFile,
          outputFile: outputFile,
        ),
        throwsFormatException,
      );
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
