import 'package:neweratv/features/search/data/search_models.dart';
import 'package:neweratv/features/search/data/sse_client.dart';

final class FixtureEventSource implements SearchEventSource {
  FixtureEventSource(this.blocks);

  final List<String> blocks;

  @override
  Stream<SearchEvent> events(Uri url, Map<String, String> headers) async* {
    for (final block in blocks) {
      yield* Stream<SearchEvent>.fromIterable(parseSseBlock(block));
    }
  }
}
