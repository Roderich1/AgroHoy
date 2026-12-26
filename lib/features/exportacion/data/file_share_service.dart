import 'package:share_plus/share_plus.dart';

/// Platform share wrapper for exported `.xlsx`, `.pdf`, and `.zip` files.
class FileShareService {
  const FileShareService();

  Future<void> shareFile(
    String filePath, {
    String? subject,
    String? text,
  }) async {
    await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[XFile(filePath)],
        subject: subject,
        text: text,
      ),
    );
  }

  /// Shares plain text (e.g. a WhatsApp-friendly producer summary).
  Future<void> shareText(String text, {String? subject}) async {
    await SharePlus.instance.share(
      ShareParams(text: text, subject: subject),
    );
  }
}
