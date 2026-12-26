import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/services/excerpt_obsidian.dart';
import 'package:reeder/features/excerpts/excerpts.dart';

Future<Excerpt> _insertExcerpt(
  AppDatabase db, {
  required int scope,
  required String quote,
  String note = '',
}) async {
  await db.customStatement(
      'INSERT INTO excerpts(scope,article_id,title,source,url,quote,context,note,reader,saved_ms) VALUES(?,1,?,?,?,?,?,?,0,?)',
      [scope, 'Title $quote', 'Feed', 'https://test/$quote', quote, '', note, DateTime.now().millisecondsSinceEpoch]);
  final row = await db.customSelect(
      'SELECT * FROM excerpts WHERE scope=? ORDER BY id DESC LIMIT 1',
      variables: [Variable(scope)]).getSingle();
  return Excerpt(row);
}

void main() {
  late AppDatabase db;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    db = AppDatabase.instance;
  });
  tearDown(AppDatabase.shutdown);

  test('appends only unseen excerpts and keeps handwritten content', () async {
    final dir = await Directory.systemTemp.createTemp('reeder-obsidian-');
    addTearDown(() => dir.delete(recursive: true));
    final a = await _insertExcerpt(db, scope: 0, quote: 'Quote A', note: 'secret A');
    final b = await _insertExcerpt(db, scope: 0, quote: 'Quote B');
    final other = await _insertExcerpt(db, scope: 1, quote: 'Other');
    const exporter = ExcerptObsidianExporter();

    final first = await exporter.export(
        directoryPath: dir.path, scope: 0, entries: [a, b, other]);
    expect(first.appended, 2);
    final file = File(first.path);
    var content = await file.readAsString();
    expect('> Quote A'.allMatches(content), hasLength(1));
    expect(content, contains('Quote B'));
    expect(content, isNot(contains('secret A')));
    expect(content, isNot(contains('Other')));

    await file.writeAsString('$content\nMy handwritten note\n', flush: true);
    final repeat = await exporter.export(
        directoryPath: dir.path, scope: 0, entries: [a, b]);
    expect(repeat.appended, 0);
    content = await file.readAsString();
    expect(content, contains('My handwritten note'));
    expect('> Quote A'.allMatches(content), hasLength(1));

    final c = await _insertExcerpt(db, scope: 0, quote: 'Quote C');
    final next = await exporter.export(
        directoryPath: dir.path, scope: 0, entries: [a, b, c]);
    expect(next.appended, 1);
    content = await file.readAsString();
    expect(content, contains('My handwritten note'));
    expect('> Quote A'.allMatches(content), hasLength(1));
    expect(content, contains('Quote C'));

    final scoped = await exporter.export(
        directoryPath: dir.path, scope: 1, entries: [a, other]);
    expect(scoped.appended, 1);
    final otherFile = await File(scoped.path).readAsString();
    expect(otherFile, contains('Other'));
    expect(otherFile, isNot(contains('> Quote A')));
    expect(await file.readAsString(), content);
  });

  test('includeNotes controls export of private notes', () async {
    final dir = await Directory.systemTemp.createTemp('reeder-obsidian-');
    addTearDown(() => dir.delete(recursive: true));
    final entry = await _insertExcerpt(db, scope: 0, quote: 'Quoted', note: 'included note');
    const exporter = ExcerptObsidianExporter();
    final result = await exporter.export(
        directoryPath: dir.path,
        scope: 0,
        entries: [entry],
        includeNotes: true);
    expect(result.appended, 1);
    expect(await File(result.path).readAsString(), contains('included note'));
  });

  test('unwritable directory fails safely without touching existing file',
      () async {
    final dir = await Directory.systemTemp.createTemp('reeder-obsidian-');
    addTearDown(() async {
      await Process.run('chmod', ['755', dir.path]);
      await dir.delete(recursive: true);
    });
    final existing = File('${dir.path}/Reeder Excerpts.md');
    await existing.writeAsString('Handwritten start\n', flush: true);
    await Process.run('chmod', ['555', dir.path]);
    final entry = await _insertExcerpt(db, scope: 0, quote: 'New quote');

    await expectLater(
        const ExcerptObsidianExporter().export(
            directoryPath: dir.path, scope: 0, entries: [entry]),
        throwsA(isA<FileSystemException>()));
    expect(await existing.readAsString(), 'Handwritten start\n');

    await expectLater(
        const ExcerptObsidianExporter().export(
            directoryPath: '${dir.path}/missing', scope: 0, entries: [entry]),
        throwsA(isA<FileSystemException>()));
  });
}
