import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Applies a standard BSDIFF40 patch without loading either APK into memory.
class Bsdiff40Applier {
  static const int _headerLength = 32;
  static const int _maxOutputBytes = 512 * 1024 * 1024;
  static const int _chunkSize = 64 * 1024;

  static Future<void> apply({
    required File oldFile,
    required File patchFile,
    required File outputFile,
  }) async {
    if (!await oldFile.exists() || !await patchFile.exists()) {
      throw const FileSystemException('Falta el APK base o el parche diferencial.');
    }

    final patchLength = await patchFile.length();
    if (patchLength < _headerLength) {
      throw const FormatException('El parche diferencial está incompleto.');
    }

    final patchHandle = await patchFile.open();
    late final int controlLength;
    late final int diffLength;
    late final int newSize;
    try {
      final header = await patchHandle.read(_headerLength);
      if (header.length != _headerLength ||
          String.fromCharCodes(header.sublist(0, 8)) != 'BSDIFF40') {
        throw const FormatException('El formato del parche diferencial no es compatible.');
      }
      controlLength = _readOffset(header, 8);
      diffLength = _readOffset(header, 16);
      newSize = _readOffset(header, 24);
      if (controlLength <= 0 ||
          diffLength <= 0 ||
          newSize <= 0 ||
          newSize > _maxOutputBytes ||
          _headerLength + controlLength + diffLength > patchLength) {
        throw const FormatException('La estructura del parche diferencial no es válida.');
      }
    } finally {
      await patchHandle.close();
    }

    final controlStart = _headerLength;
    final diffStart = controlStart + controlLength;
    final extraStart = diffStart + diffLength;
    final directory = outputFile.parent;
    final suffix = DateTime.now().microsecondsSinceEpoch.toString();
    final controlFile = File('\${directory.path}/.eshok-bsdiff-control-\$suffix');
    final diffFile = File('\${directory.path}/.eshok-bsdiff-diff-\$suffix');
    final extraFile = File('\${directory.path}/.eshok-bsdiff-extra-\$suffix');

    try {
      await Future.wait([
        _decodeSegment(patchFile, controlStart, diffStart, controlFile),
        _decodeSegment(patchFile, diffStart, extraStart, diffFile),
        _decodeSegment(patchFile, extraStart, patchLength, extraFile),
      ]);

      final controls = await controlFile.readAsBytes();
      if (controls.isEmpty || controls.length % 24 != 0) {
        throw const FormatException('La tabla de operaciones del parche está dañada.');
      }

      final oldLength = await oldFile.length();
      final oldHandle = await oldFile.open();
      final diffReader = _PatchByteReader(diffFile.openRead());
      final extraReader = _PatchByteReader(extraFile.openRead());
      final sink = outputFile.openWrite();
      var oldPosition = 0;
      var newPosition = 0;
      var controlOffset = 0;

      try {
        while (newPosition < newSize) {
          if (controlOffset + 24 > controls.length) {
            throw const FormatException('El parche terminó antes de reconstruir el APK.');
          }
          final diffCount = _readOffset(controls, controlOffset);
          final extraCount = _readOffset(controls, controlOffset + 8);
          final seekAdjustment = _readOffset(controls, controlOffset + 16);
          controlOffset += 24;

          if (diffCount < 0 ||
              extraCount < 0 ||
              diffCount + extraCount > newSize - newPosition) {
            throw const FormatException('El parche contiene longitudes no válidas.');
          }

          var remainingDiff = diffCount;
          while (remainingDiff > 0) {
            final count = remainingDiff < _chunkSize ? remainingDiff : _chunkSize;
            final diffBytes = await diffReader.readExact(count);
            final oldBytes = await _readOldChunk(
              oldHandle,
              oldLength,
              oldPosition,
              count,
            );
            for (var i = 0; i < count; i++) {
              diffBytes[i] = (diffBytes[i] + oldBytes[i]) & 0xff;
            }
            sink.add(diffBytes);
            oldPosition += count;
            newPosition += count;
            remainingDiff -= count;
          }

          var remainingExtra = extraCount;
          while (remainingExtra > 0) {
            final count = remainingExtra < _chunkSize ? remainingExtra : _chunkSize;
            final bytes = await extraReader.readExact(count);
            sink.add(bytes);
            newPosition += count;
            remainingExtra -= count;
          }

          oldPosition += seekAdjustment;
        }

        if (newPosition != newSize) {
          throw const FormatException('El APK reconstruido tiene un tamaño incorrecto.');
        }
        await sink.flush();
      } finally {
        await sink.close();
        await diffReader.cancel();
        await extraReader.cancel();
        await oldHandle.close();
      }

      if (await outputFile.length() != newSize) {
        throw const FileSystemException('No se pudo reconstruir el APK completo.');
      }
    } catch (_) {
      if (await outputFile.exists()) await outputFile.delete();
      rethrow;
    } finally {
      for (final file in [controlFile, diffFile, extraFile]) {
        if (await file.exists()) {
          try {
            await file.delete();
          } catch (_) {}
        }
      }
    }
  }

  static Future<void> _decodeSegment(
    File patch,
    int start,
    int end,
    File output,
  ) async {
    if (start < 0 || end <= start) {
      throw const FormatException('El parche contiene un bloque comprimido no válido.');
    }
    await patch
        .openRead(start, end)
        .transform(const BZip2Codec().decoder)
        .pipe(output.openWrite());
  }

  static Future<Uint8List> _readOldChunk(
    RandomAccessFile oldFile,
    int oldLength,
    int oldPosition,
    int count,
  ) async {
    final result = Uint8List(count);
    final validStart = oldPosition < 0 ? 0 : oldPosition;
    final requestedEnd = oldPosition + count;
    final validEnd = requestedEnd < oldLength ? requestedEnd : oldLength;
    if (validEnd <= validStart) return result;

    await oldFile.setPosition(validStart);
    final bytes = await oldFile.read(validEnd - validStart);
    if (bytes.length != validEnd - validStart) {
      throw const FileSystemException('No se pudo leer el APK base completo.');
    }
    final targetOffset = validStart - oldPosition;
    result.setRange(targetOffset, targetOffset + bytes.length, bytes);
    return result;
  }

  static int _readOffset(List<int> bytes, int offset) {
    if (offset < 0 || offset + 8 > bytes.length) {
      throw const FormatException('El encabezado del parche está incompleto.');
    }
    var value = bytes[offset + 7] & 0x7f;
    for (var i = 6; i >= 0; i--) {
      value = value * 256 + bytes[offset + i];
    }
    return (bytes[offset + 7] & 0x80) == 0 ? value : -value;
  }
}

class _PatchByteReader {
  _PatchByteReader(Stream<List<int>> stream) : _iterator = StreamIterator(stream);

  final StreamIterator<List<int>> _iterator;
  List<int> _chunk = const [];
  int _offset = 0;

  Future<Uint8List> readExact(int length) async {
    if (length < 0) throw ArgumentError.value(length, 'length');
    final output = Uint8List(length);
    var written = 0;

    while (written < length) {
      if (_offset >= _chunk.length) {
        if (!await _iterator.moveNext()) {
          throw const FormatException('El bloque de datos del parche está truncado.');
        }
        _chunk = _iterator.current;
        _offset = 0;
        continue;
      }

      final remainingRequested = length - written;
      final remainingChunk = _chunk.length - _offset;
      final count = remainingRequested < remainingChunk ? remainingRequested : remainingChunk;
      output.setRange(written, written + count, _chunk, _offset);
      written += count;
      _offset += count;
    }
    return output;
  }

  Future<void> cancel() => _iterator.cancel();
}
