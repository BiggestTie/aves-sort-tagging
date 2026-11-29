import 'package:aves/model/tags/comic_import.dart';
import 'package:aves/model/tags/online/online_tag_suggester.dart';
import 'package:test/test.dart';

void main() {
  const sample = '''{"id":340093,"title":{"english":"[Yuzuya (Yuzuha)] Mukuchi na Tosho Iin to Sex Zuke. | Addicted to Sex With a Taciturn Library Committee Member [English] {2d-market.com} [Decensored] [Digital]","japanese":"[ゆずや (ユズハ)] 無口な図書委員とセックス漬け。 [英訳] [無修正] [DL版]"},"num_pages":51,"tags":[
    {"id":33172,"type":"category","name":"doujinshi"},
    {"id":17249,"type":"language","name":"translated"},
    {"id":2937,"type":"tag","name":"big breasts"},
    {"id":609,"type":"parody","name":"original"},
    {"id":1,"type":"parody","name":"blue archive"},
    {"id":2,"type":"character","name":"asuna ichinose"},
    {"id":3,"type":"tag","name":"eye-covering bang"},
    {"id":4,"type":"artist","name":"yuzuha"},
    {"id":5,"type":"group","name":"yuzuya"}
  ]}''';

  test('English title only, without circle, language and release groups', () {
    final meta = ComicZipMeta.parse(sample, fallbackName: 'x.zip');
    expect(meta.title, 'Addicted to Sex With a Taciturn Library Committee Member');
    expect(meta.sourceUrl, 'https://nhentai.net/g/340093/');
  });

  test('title cleanup', () {
    expect(ComicZipMeta.cleanTitle('(C102) [Circle (Artist)] Some Title (Blue Archive) [English]'), 'Some Title');
    expect(ComicZipMeta.cleanTitle('Plain Title'), 'Plain Title');
    // only groups: kept rather than empty, without the tag separator
    expect(ComicZipMeta.cleanTitle('[Only Groups]'), '[Only Groups]');
  });

  test('tags by category, with Danbooru-style names', () {
    final tags = ComicZipMeta.parse(sample, fallbackName: 'x.zip').tags;
    expect(tags.franchises, ['blue_archive']);
    expect(tags.characters, ['asuna_ichinose']);
    expect(tags.artists, ['yuzuha', 'yuzuya']);
    expect(tags.general, ['doujinshi', 'translated', 'big_breasts', 'eye-covering_bang']);
  });

  test('suggestions from meta tags', () {
    final tags = ComicZipMeta.parse(sample, fallbackName: 'x.zip').tags;
    final suggester = OnlineTagSuggester(knownTags: {'Big Breasts'}, catalogLookup: (_, _) => null);
    final suggestions = suggester.suggest(tags);
    final targets = suggestions.map((v) => v.target).toSet();
    expect(targets, containsAll(['Blue Archive|Asuna Ichinose', 'Artist|Yuzuha', 'Big Breasts']));
    expect(suggestions.firstWhere((v) => v.target == 'Big Breasts').recommended, isTrue);
    expect(suggestions.firstWhere((v) => v.target == 'Doujinshi').recommended, isFalse);
  });

  test('missing or broken metadata falls back to the file name', () {
    expect(ComicZipMeta.parse(null, fallbackName: '[Artist] My Comic.zip').title, 'My Comic');
    expect(ComicZipMeta.parse('not json', fallbackName: 'Other.zip').title, 'Other');
    expect(ComicZipMeta.parse(null, fallbackName: 'Other.zip').tags.isEmpty, isTrue);
  });

  test('page file names keep the reading order', () {
    final names = ComicZipMeta.pageFileNames(['10.jpg', '2.png', '1.jpg']);
    expect(names, {'1.jpg': '001.jpg', '2.png': '002.png', '10.jpg': '003.jpg'});
  });

  test('folder names are safe', () {
    expect(ComicZipMeta.folderName('What? A: Title / Part 2'), 'What A Title Part 2');
  });

  test('only JPEG and PNG pages are kept as is', () {
    expect(ComicZipMeta.isTaggableImage('001.JPG'), isTrue);
    expect(ComicZipMeta.isTaggableImage('pages/2.png'), isTrue);
    expect(ComicZipMeta.isTaggableImage('3.webp'), isFalse);
  });
}
