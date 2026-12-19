final class StableMarkdownProjection {
  const StableMarkdownProjection(this.stable, this.unstableTail);
  final String stable;
  final String unstableTail;
}

abstract final class StreamingBlockProjector {
  static StableMarkdownProjection project(
    String source, {
    bool isFinal = false,
  }) {
    if (isFinal) return StableMarkdownProjection(source, '');
    final lines = RegExp(r'.*\n|.+$')
        .allMatches(source)
        .map((m) => m.group(0)!)
        .toList();
    var offset = 0;
    var stableEnd = 0;
    String? codeFence;
    var mathBlock = false;
    for (final line in lines) {
      final trimmed = line.trim();
      final fence = RegExp(r'^\s*(`{3,}|~{3,})').firstMatch(line);
      if (fence != null) {
        final marker = fence.group(1)![0];
        if (codeFence == null) {
          codeFence = marker;
        } else if (codeFence == marker) {
          codeFence = null;
        }
      } else if (codeFence == null &&
          RegExp(r'^\s*\$\$\s*$').hasMatch(trimmed)) {
        mathBlock = !mathBlock;
      }
      offset += line.length;
      if (codeFence == null && !mathBlock && trimmed.isEmpty)
        stableEnd = offset;
    }
    return StableMarkdownProjection(
      source.substring(0, stableEnd),
      source.substring(stableEnd),
    );
  }
}
