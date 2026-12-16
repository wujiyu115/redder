import 'dart:convert';

class SavedSearch {
  final String query;
  final SearchOptions options;
  const SavedSearch(this.query, this.options);

  String encode() => jsonEncode({
        'query': query,
        'field': options.field.name,
        'feed': options.feedId,
        'folder': options.folderId,
        'tag': options.tagId,
        'days': options.days,
        'starred': options.starred,
        'unread': options.unread,
      });

  factory SavedSearch.decode(String value) {
    final data = jsonDecode(value) as Map<String, dynamic>;
    return SavedSearch(
        data['query'] as String,
        SearchOptions(
            field: SearchField.values.byName(data['field'] as String),
            feedId: data['feed'] as int?,
            folderId: data['folder'] as int?,
            tagId: data['tag'] as int?,
            days: data['days'] as int,
            starred: data['starred'] as bool,
            unread: data['unread'] as bool));
  }
}

enum SearchField { all, title, summary, content }

class SearchOptions {
  final SearchField field;
  final int? feedId;
  final int? folderId;
  final int? tagId;
  static const thisWeek = -1;
  final int days;

  DateTime? since(DateTime now) {
    if (days == thisWeek) {
      return DateTime(now.year, now.month, now.day - now.weekday + 1);
    }
    return days > 0 ? now.subtract(Duration(days: days)) : null;
  }

  final bool starred;
  final bool unread;

  const SearchOptions(
      {this.field = SearchField.all,
      this.feedId,
      this.folderId,
      this.tagId,
      this.days = 0,
      this.starred = false,
      this.unread = false});

  bool get active =>
      field != SearchField.all ||
      feedId != null ||
      folderId != null ||
      tagId != null ||
      days != 0 ||
      starred ||
      unread;
}
