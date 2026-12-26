import 'dart:convert';
import 'dart:io';

import '../../features/excerpts/excerpts.dart';

class ObsidianExportResult {
  const ObsidianExportResult({required this.path, required this.appended});

  final String path;
  final int appended;
}

/// Appends new excerpts to a Markdown file inside a user-chosen directory and
/// remembers exported excerpt IDs in a ledger so repeated exports do not
/// duplicate entries or touch handwritten content.
class ExcerptObsidianExporter {
  const ExcerptObsidianExporter({
    this.ledgerFileName = '.reeder-excerpts-ledger.json',
  });

  final String ledgerFileName;

  String fileNameFor(int scope) =>
      scope == 0 ? 'Reeder Excerpts.md' : 'Reeder Excerpts ($scope).md';

  Future<ObsidianExportResult> export({
    required String directoryPath,
    required int scope,
    required List<Excerpt> entries,
    bool includeNotes = false,
  }) async {
    final dir = Directory(directoryPath);
    if (!await dir.exists()) {
      throw FileSystemException('Export directory not found', directoryPath);
    }
    final fileName = fileNameFor(scope);
    final file = File('${dir.path}/$fileName');
    final ledgerFile = File('${dir.path}/$ledgerFileName');
    final ledger = await _readLedger(ledgerFile);
    final key = '$scope:$fileName';
    final exported = _ledgerIds(ledger[key]);
    final fresh = entries
        .where((entry) => entry.scope == scope && !exported.contains(entry.id))
        .toList();
    if (fresh.isEmpty) {
      return ObsidianExportResult(path: file.path, appended: 0);
    }

    final hadFile = await file.exists();
    final existing = hadFile ? await file.readAsString() : '';
    final separator = existing.isEmpty || existing.endsWith('\n\n')
        ? ''
        : existing.endsWith('\n')
            ? '\n'
            : '\n\n';
    final content =
        '$existing$separator${excerptsMarkdown(fresh, includeNotes: includeNotes)}';
    ledger[key] = [...exported, ...fresh.map((entry) => entry.id)];
    final nonce = DateTime.now().microsecondsSinceEpoch;
    final temp = File('${dir.path}/.reeder-excerpts-$nonce.tmp');
    final ledgerTemp = File('${dir.path}/.reeder-ledger-$nonce.tmp');
    try {
      // Both temp files are written before the originals are replaced so an
      // unwritable directory fails without touching existing content.
      await temp.writeAsString(content, flush: true);
      await ledgerTemp.writeAsString(jsonEncode(ledger), flush: true);
      await temp.rename(file.path);
      try {
        await ledgerTemp.rename(ledgerFile.path);
      } catch (_) {
        // Roll back the markdown so a retry does not append the same entries again.
        try {
          if (hadFile) {
            final restore = File('${dir.path}/.reeder-restore-$nonce.tmp');
            await restore.writeAsString(existing, flush: true);
            await restore.rename(file.path);
          } else if (await file.exists()) {
            await file.delete();
          }
        } catch (_) {
          // Best-effort rollback; the ledger error is rethrown below.
        }
        rethrow;
      }
    } catch (_) {
      for (final leftover in [temp, ledgerTemp]) {
        try {
          if (await leftover.exists()) await leftover.delete();
        } catch (_) {
          // Best-effort cleanup; the original files stay untouched.
        }
      }
      rethrow;
    }
    return ObsidianExportResult(path: file.path, appended: fresh.length);
  }

  Future<Map<String, dynamic>> _readLedger(File file) async {
    if (!await file.exists()) return {};
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return {};
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid excerpt ledger');
    }
    return decoded;
  }

  Set<int> _ledgerIds(Object? value) {
    if (value == null) return {};
    if (value is! List) throw const FormatException('Invalid excerpt ledger');
    return value
        .whereType<num>()
        .map((id) => id.toInt())
        .toSet();
  }
}
