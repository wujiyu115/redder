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

  bool get isValid =>
      query.trim().isNotEmpty && options.days >= SearchOptions.thisWeek;

  factory SavedSearch.decode(String value) {
    final Object? data;
    try {
      data = jsonDecode(value);
    } on FormatException {
      throw const InvalidSavedSearch();
    }
    if (data
        case {
          'query': String query,
          'field': String field,
          'feed': int? feed,
          'folder': int? folder,
          'tag': int? tag,
          'days': int days,
          'starred': bool starred,
          'unread': bool unread,
        }) {
      final searchField =
          SearchField.values.where((f) => f.name == field).firstOrNull;
      if (searchField != null) {
        final search = SavedSearch(
            query,
            SearchOptions(
              field: searchField,
              feedId: feed,
              folderId: folder,
              tagId: tag,
              days: days,
              starred: starred,
              unread: unread,
            ));
        if (search.isValid) return search;
      }
    }
    throw const InvalidSavedSearch();
  }
}

class InvalidSavedSearch extends FormatException {
  const InvalidSavedSearch() : super('Invalid saved search');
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
