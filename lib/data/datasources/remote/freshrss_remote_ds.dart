import 'google_reader_api.dart';
import 'reader_remote_ds.dart';

class FreshRssRemoteDataSource extends ReaderRemoteDataSource {
  FreshRssRemoteDataSource({required String serverUrl})
      : super(
          serverUrl:
              '${serverUrl.replaceFirst(RegExp(r'/+$'), '')}/api/greader.php',
          freshRss: true,
        );

  @override
  Future<List<GReaderTag>> getTags() async =>
      (await super.getTags()).where((tag) => tag.type == 'folder').toList();

  // FreshRSS routes both folder and article-tag writes by label name.
  Future<void> _requireFolder(String id) async {
    final matches = (await super.getTags()).where((tag) => tag.id == id);
    if (matches.length != 1 || matches.single.type != 'folder') {
      throw StateError('Missing or ambiguous FreshRSS category');
    }
  }

  @override
  Future<void> renameTag(String tagId, String newName) async {
    await _requireFolder(tagId);
    await super.renameTag(tagId, newName);
  }

  @override
  Future<void> deleteTag(String tagId) async {
    await _requireFolder(tagId);
    await super.deleteTag(tagId);
  }
}
