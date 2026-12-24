import 'package:flutter/services.dart';

/// The phone's part: a private cache file for the book, the system "save as"
/// window and the share sheet. Android only.
class BookFiles {
  const BookFiles([this.channel = const MethodChannel('kashyap/family_book')]);

  final MethodChannel channel;

  /// An empty place in the app cache; older books are cleared first.
  Future<String> newFile() async =>
      (await channel.invokeMethod<String>('newFile'))!;

  /// False when the person closed the window without saving.
  Future<bool> save(String path, String fileName) async =>
      await channel.invokeMethod<bool>(
          'save', {'path': path, 'fileName': fileName}) ??
      false;

  Future<void> share(String path, String chooserTitle) => channel
      .invokeMethod('share', {'path': path, 'chooserTitle': chooserTitle});

  Future<void> discard(String path) async {
    try {
      await channel.invokeMethod<Object?>('discard', {'path': path});
    } on PlatformException {
      // The next book clears it.
    } on MissingPluginException {
      // Nothing to clear without the phone side.
    }
  }
}
