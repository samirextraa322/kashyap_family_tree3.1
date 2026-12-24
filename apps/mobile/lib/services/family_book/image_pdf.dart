import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Writes a PDF whose A4 pages are each one picture, one page at a time, so no
/// more than one page is ever held in memory. The text is already shaped by
/// Flutter, so Devanagari is exactly as on screen.
class ImagePdfWriter {
  ImagePdfWriter(this.file) : _out = file.openSync(mode: FileMode.write) {
    _write(latin1.encode('%PDF-1.4\n%\u00e2\u00e3\u00cf\u00d3\n'));
  }

  final File file;
  final RandomAccessFile _out;
  int _length = 0;
  bool _closed = false;

  /// Object 1 is the catalogue and object 2 the page list, written last.
  final Map<int, int> _offsets = {};
  final List<int> _pageObjects = [];
  int _next = 3;

  void _write(List<int> bytes) {
    _out.writeFromSync(bytes);
    _length += bytes.length;
  }

  void _object(int number, String dictionary, [List<int>? stream]) {
    _offsets[number] = _length;
    _write(ascii.encode('$number 0 obj\n$dictionary\n'));
    if (stream != null) {
      _write(ascii.encode('stream\n'));
      _write(stream);
      _write(ascii.encode('\nendstream\n'));
    }
    _write(ascii.encode('endobj\n'));
  }

  /// Adds one page from raw RGBA pixels.
  Future<void> addPage(Uint8List rgba, int width, int height) async {
    final data = await compressRgb(rgba);
    final image = _next++, content = _next++, page = _next++;
    _object(
        image,
        '<< /Type /XObject /Subtype /Image /Width $width /Height $height '
        '/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode '
        '/Length ${data.length} >>',
        data);
    final draw = ascii.encode('q 595 0 0 842 0 0 cm /P Do Q');
    _object(content, '<< /Length ${draw.length} >>', draw);
    _object(
        page,
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
        '/Resources << /XObject << /P $image 0 R >> >> '
        '/Contents $content 0 R >>');
    _pageObjects.add(page);
  }

  void finish() {
    _object(1, '<< /Type /Catalog /Pages 2 0 R >>');
    _object(
        2,
        '<< /Type /Pages /Count ${_pageObjects.length} /Kids '
        '[${_pageObjects.map((p) => '$p 0 R').join(' ')}] >>');
    final xref = _length;
    final table = StringBuffer('xref\n0 $_next\n0000000000 65535 f \n');
    for (var i = 1; i < _next; i++) {
      table.write('${_offsets[i]!.toString().padLeft(10, '0')} 00000 n \n');
    }
    table.write(
        'trailer\n<< /Size $_next /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
    _write(ascii.encode(table.toString()));
    close();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _out.closeSync();
  }
}

/// Drops the alpha byte and deflates, away from the screen's thread.
Future<Uint8List> compressRgb(Uint8List rgba) {
  final pixels = TransferableTypedData.fromList([rgba]);
  return Isolate.run(() {
    final source = pixels.materialize().asUint8List();
    final rgb = Uint8List(source.length ~/ 4 * 3);
    for (var i = 0, o = 0; i < source.length; i += 4) {
      rgb[o++] = source[i];
      rgb[o++] = source[i + 1];
      rgb[o++] = source[i + 2];
    }
    return Uint8List.fromList(ZLibCodec(level: 6).encode(rgb));
  });
}
