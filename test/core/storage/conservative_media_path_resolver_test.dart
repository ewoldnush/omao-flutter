import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/conservative_media_path_resolver.dart';
import 'package:path/path.dart' as p;

import '../../support/test_resources.dart';

class _TreeReader implements MediaBasenameTreeReader {
  const _TreeReader(this.listing);
  final MediaBasenameTreeListing listing;

  @override
  Future<MediaBasenameTreeListing> enumerate(String imports) async => listing;
}

void main() {
  late TestResources resources;
  late Directory root;
  late String imports;

  setUp(() async {
    resources = TestResources();
    root = await resources.temporaryDirectory('conservative_media_');
    imports = p.join(root.path, 'imports');
    await Directory(imports).create();
  });
  tearDown(() => resources.dispose());

  MediaFilenameComparator exact() =>
      (a, b) =>
          a == b ? FilenameComparison.equal : FilenameComparison.different;

  test('core.storage.media-path.basename.preserves-all-candidates', () async {
    await File(p.join(imports, 'song.srt')).writeAsString('root');
    await File(
      p.join(imports, 'custom', 'deep', 'song.srt'),
    ).create(recursive: true);
    final index = await MediaBasenameIndex.build(
      imports,
      reader: _TreeReader(
        MediaBasenameTreeListing(
          files: [
            p.join(imports, 'song.srt'),
            p.join(imports, 'custom', 'deep', 'song.srt'),
          ],
          complete: true,
        ),
      ),
    );
    final resolver = ConservativeMediaPathResolver(
      userRoot: root.path,
      imports: imports,
      compareNames: exact(),
      index: index,
    );
    final result = await resolver.resolve('song.srt');
    expect(index.complete, isTrue);
    expect(result.status, MediaReferenceStatus.ambiguous);
    expect(result.candidates, hasLength(2));
    expect(result.mayMigrate, isFalse);
  });

  test('core.storage.media-path.basename.rejects-incomplete-index', () async {
    await File(p.join(imports, 'song.srt')).writeAsString('root');
    await Link(p.join(imports, 'link')).create(root.path);
    final index = await MediaBasenameIndex.build(
      imports,
      reader: _TreeReader(
        MediaBasenameTreeListing(
          files: [p.join(imports, 'song.srt')],
          complete: false,
        ),
      ),
    );
    final resolver = ConservativeMediaPathResolver(
      userRoot: root.path,
      imports: imports,
      compareNames: exact(),
      index: index,
    );
    final result = await resolver.resolve('song.srt');
    expect(index.complete, isFalse);
    expect(result.status, MediaReferenceStatus.uncertain);
    expect(result.candidates, hasLength(1));
  });

  test('core.storage.media-path.external-remains-uncertain', () async {
    final resolver = ConservativeMediaPathResolver(
      userRoot: root.path,
      imports: imports,
      compareNames: exact(),
    );
    expect(
      (await resolver.resolve('/untrusted/song.mp3')).status,
      MediaReferenceStatus.uncertain,
    );
    expect(
      (await resolver.resolve('folder/../song.mp3')).status,
      MediaReferenceStatus.uncertain,
    );
  });
}
