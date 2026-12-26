/// Reads text runs from the uncompressed PDF produced by dart_pdf's TrueType
/// renderer. This is a fixture reader, not a parser for arbitrary PDF files.
List<String> readEmbeddedFontTextRuns(String pdf) {
  final objects = <String, String>{
    for (final object in RegExp(
      r'^(\d+) 0 obj\s+([\s\S]*?)\s+endobj\b',
      multiLine: true,
    ).allMatches(pdf))
      object[1]!: object[2]!,
  };
  final fontMaps = <String, Map<int, int>>{};
  for (final MapEntry(key: objectId, value: body) in objects.entries) {
    final unicodeId = RegExp(r'/ToUnicode\s+(\d+) 0 R\b').firstMatch(body)?[1];
    if (unicodeId == null) continue;
    final map = objects[unicodeId]!;
    final entries = RegExp(r'beginbfchar\s+([\s\S]+?)endbfchar')
        .firstMatch(map)![1]!;
    fontMaps[objectId] = {
      for (final pair in RegExp(
        r'<([\da-fA-F]{4})>\s+<([\da-fA-F]+)>',
      ).allMatches(entries))
        int.parse(pair[1]!, radix: 16): int.parse(pair[2]!, radix: 16),
    };
  }

  return [
    for (final run in RegExp(
      r'\bBT\s+/F(\d+)\s+(?:(?!\bET\b)[\s\S])*?\[<([\da-fA-F]+)>\]TJ\s+ET\b',
    ).allMatches(pdf))
      _decodeRun(fontMaps[run[1]!]!, run[2]!),
  ];
}

String _decodeRun(Map<int, int> map, String run) => String.fromCharCodes([
  for (var offset = 0; offset < run.length; offset += 4)
    map[int.parse(run.substring(offset, offset + 4), radix: 16)]!,
]);
