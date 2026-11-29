import 'package:aves/model/tags/tag_rename.dart';
import 'package:test/test.dart';

void main() {
  test('renames a tag and the tags below it', () {
    expect(TagRename.renamed('Clothes|Shirt|Green Shirt', 'Clothes', 'Outfit'), 'Outfit|Shirt|Green Shirt');
    expect(TagRename.renamed('Clothes|Shirt', 'Clothes|Shirt', 'Outfit|Top'), 'Outfit|Top');
    expect(TagRename.renamed('Clothes Extra', 'Clothes', 'Outfit'), null);
    expect(TagRename.renamed('Thigh Highs', 'Thigh Highs', 'Outfit|Socks|Thighhighs'), 'Outfit|Socks|Thighhighs');
    expect(TagRename.renamedOrSame('waifu', 'Clothes', 'Outfit'), 'waifu');
  });
}
