import 'package:dio/dio.dart';

import 'api.dart';
import 'comic_session.dart';
import 'local_store.dart';

typedef PreparedReading = ({
  Chapter chapter,
  ComicSession? comic,
  Mark? mark,
  double font,
  double spacing,
  bool localError,
});

/// A server read must always succeed before local history can be used.
/// The screen owns the returned comic session and commits the open only
/// after checking that the same account and request are still current.
class ReadingRepository {
  const ReadingRepository(this.api, this.store, this.owner);
  final Api api;
  final LocalStore store;
  final String owner;

  Future<PreparedReading?> prepare(Variant variant, CancelToken token) async {
    final chapter = await api.read(variant, token);
    if (token.isCancelled) return null;
    if (chapter.revision < 1 ||
        (chapter.segments.isEmpty && chapter.body.trim().isEmpty)) {
      throw const ApiProblem('محتوای فصل معتبر نیست.');
    }
    var localError = false;
    if (chapter.position != null) {
      try {
        await store.applyPosition(owner, variant.id, chapter.position);
      } catch (_) {
        localError = true;
      }
    }
    if (token.isCancelled) return null;
    Mark? saved;
    var prefs = (font: 20.0, spacing: 1.9);
    try {
      saved = await store.read(owner, variant.id);
      prefs = await store.preferences(owner);
    } catch (_) {
      localError = true;
    }
    if (token.isCancelled) return null;
    final mark = resolvePosition(chapter, saved);
    ComicSession? comic;
    if (chapter.segments.isNotEmpty) {
      final first = chapter.segments.indexWhere((p) => p.id == mark?.offset);
      comic = await ComicSession.open(
        api,
        chapter,
        first < 0 ? 0 : first,
        token,
      );
      if (token.isCancelled) {
        comic.dispose();
        return null;
      }
    }
    return (
      chapter: chapter,
      comic: comic,
      mark: mark,
      font: prefs.font,
      spacing: prefs.spacing,
      localError: localError,
    );
  }

  /// Web positions have a percentage and revision zero. Text offsets are
  /// UTF-16 indices, while comic offsets identify a panel, never its index.
  static Mark? resolvePosition(Chapter chapter, Mark? saved) {
    if (saved == null) return null;
    final panels = chapter.segments;
    if (saved.revision == chapter.revision &&
        (panels.isEmpty
            ? saved.offset >= 0 && saved.offset <= chapter.body.length
            : panels.any((p) => p.id == saved.offset))) {
      return saved;
    }
    final fraction = saved.fraction.clamp(0.0, 1.0);
    final offset = panels.isEmpty
        ? (fraction * chapter.body.length).round()
        : panels[(fraction * (panels.length - 1)).round()].id;
    return Mark(
      chapter.revision,
      offset,
      saved.furthest,
      saved.complete,
      fraction: fraction,
    );
  }
}
