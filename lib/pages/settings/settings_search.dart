part of 'settings_page.dart';

class SettingsSearchScope extends InheritedWidget {
  const SettingsSearchScope({
    super.key,
    required this.query,
    required super.child,
  });

  final String query;

  static String queryOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<SettingsSearchScope>()
            ?.query ??
        '';
  }

  @override
  bool updateShouldNotify(SettingsSearchScope oldWidget) =>
      query != oldWidget.query;
}

class FuzzyMatchResult {
  const FuzzyMatchResult({
    required this.score,
    required this.matchedIndices,
  });

  final int score;
  final Set<int> matchedIndices;
}

class SettingsSearchEntry {
  const SettingsSearchEntry({
    required this.categoryIndex,
    required this.categoryKey,
    required this.titleKey,
    this.subtitleKey,
    this.keywords = const [],
    this.isVisible,
  });

  final int categoryIndex;
  final String categoryKey;
  final String titleKey;
  final String? subtitleKey;
  final List<String> keywords;
  final bool Function()? isVisible;

  bool get visible => isVisible?.call() ?? true;
}

class SettingsSearchResult {
  const SettingsSearchResult({
    required this.entry,
    required this.score,
    required this.titleMatches,
    required this.subtitleMatches,
    this.categoryMatches = const <int>{},
    this.matchedAlias,
    this.aliasMatches = const <int>{},
  });

  final SettingsSearchEntry entry;
  final int score;
  final Set<int> titleMatches;
  final Set<int> subtitleMatches;
  final Set<int> categoryMatches;
  final String? matchedAlias;
  final Set<int> aliasMatches;
}

List<String> _splitTokens(String normalizedQuery) {
  return normalizedQuery
      .split(RegExp(r'\s+'))
      .where((token) => token.isNotEmpty)
      .toList();
}

Set<int> _matchTokensInText(String lowerText, List<String> tokens) {
  final indices = <int>{};
  for (final token in tokens) {
    final match = _matchSingleToken(lowerText, token);
    if (match != null) {
      indices.addAll(match.matchedIndices);
    }
  }
  return indices;
}

bool _isBoundaryChar(String text, int index) {
  if (index <= 0) return true;
  final prev = text.codeUnitAt(index - 1);
  return prev == 0x20 ||
      prev == 0x2D ||
      prev == 0x5F ||
      prev == 0x2F ||
      prev == 0x28 ||
      prev == 0xFF08;
}

FuzzyMatchResult? _matchSingleToken(String lowerText, String token) {
  if (token.isEmpty || lowerText.isEmpty) return null;

  // 1) Direct substring match (highest rank).
  final directIndex = lowerText.indexOf(token);
  if (directIndex >= 0) {
    final indices = <int>{
      for (var i = directIndex; i < directIndex + token.length; i++) i,
    };
    final prefixBonus = directIndex == 0 ? 150 : 0;
    final boundaryBonus = _isBoundaryChar(lowerText, directIndex) ? 50 : 0;
    final lengthPenalty = (lowerText.length - token.length).clamp(0, 100);
    return FuzzyMatchResult(
      score: 1000 + prefixBonus + boundaryBonus - directIndex - lengthPenalty,
      matchedIndices: indices,
    );
  }

  // 2) Ordered subsequence fuzzy match (tries each occurrence of token[0] and
  // picks the tightest / most contiguous span).
  if (token.length > lowerText.length) return null;
  FuzzyMatchResult? best;
  final firstUnit = token.codeUnitAt(0);
  for (var start = 0; start < lowerText.length; start++) {
    if (lowerText.codeUnitAt(start) != firstUnit) continue;
    final matched = <int>[start];
    var ti = 1;
    var cursor = start + 1;
    var consecutive = 0;
    var boundaryHits = _isBoundaryChar(lowerText, start) ? 1 : 0;
    while (ti < token.length && cursor < lowerText.length) {
      final targetUnit = token.codeUnitAt(ti);
      var found = -1;
      for (var j = cursor; j < lowerText.length; j++) {
        if (lowerText.codeUnitAt(j) == targetUnit) {
          found = j;
          break;
        }
      }
      if (found < 0) break;
      if (found == matched.last + 1) {
        consecutive++;
      } else if (_isBoundaryChar(lowerText, found)) {
        boundaryHits++;
      }
      matched.add(found);
      cursor = found + 1;
      ti++;
    }
    if (ti < token.length) break;
    final span = matched.last - matched.first + 1;
    final gapPenalty = (span - token.length) * 8;
    final score = (400 +
            consecutive * 35 +
            boundaryHits * 15 -
            gapPenalty -
            start)
        .clamp(1, 900);
    if (best == null || score > best.score) {
      best = FuzzyMatchResult(score: score, matchedIndices: matched.toSet());
    }
  }
  return best;
}

/// Fuzzy-matches [query] against [text], returning a score and exact character
/// indices in [text] to highlight.
///
/// Supports:
/// - direct substring match (highest rank)
/// - whitespace-separated multi-token match in any order
/// - ordered subsequence fuzzy match (e.g. `"外置模式"` matching `"外置目录（SAF）下载模式"`)
FuzzyMatchResult? fuzzyMatchText(String text, String query) {
  final trimmed = query.trim().toLowerCase();
  if (trimmed.isEmpty || text.isEmpty) return null;
  final lowerText = text.toLowerCase();

  // Direct substring match against the full trimmed query.
  final direct = _matchSingleToken(lowerText, trimmed);
  if (direct != null && direct.score >= 1000) {
    return direct;
  }

  // Multi-token match in any order.
  final tokens = _splitTokens(trimmed);
  if (tokens.length > 1) {
    final combinedIndices = <int>{};
    var totalScore = 700;
    var allMatched = true;
    for (final token in tokens) {
      final tokenMatch = _matchSingleToken(lowerText, token);
      if (tokenMatch == null) {
        allMatched = false;
        break;
      }
      combinedIndices.addAll(tokenMatch.matchedIndices);
      totalScore += tokenMatch.score >= 1000 ? 60 : 20;
    }
    if (allMatched && combinedIndices.isNotEmpty) {
      final minIdx = combinedIndices.reduce(math.min);
      final maxIdx = combinedIndices.reduce(math.max);
      final spanPenalty = ((maxIdx - minIdx + 1) - combinedIndices.length)
          .clamp(0, 200);
      return FuzzyMatchResult(
        score: (totalScore - spanPenalty).clamp(1, 999),
        matchedIndices: combinedIndices,
      );
    }
  }

  // Ordered subsequence fallback (strip whitespace for single compacted pass).
  final compact = tokens.join();
  return _matchSingleToken(lowerText, compact);
}

Set<int> _collectHighlightIndices(String text, String query) {
  final trimmed = query.trim();
  if (trimmed.isEmpty || text.isEmpty) return const <int>{};
  final full = fuzzyMatchText(text, trimmed);
  if (full != null) return full.matchedIndices;

  // For multi-token queries where one token matched category/keywords and
  // another token matched this text field, still highlight matched tokens.
  final tokens = _splitTokens(trimmed.toLowerCase());
  if (tokens.length <= 1) return const <int>{};
  return _matchTokensInText(text.toLowerCase(), tokens);
}

class HighlightedText extends StatelessWidget {
  const HighlightedText({
    super.key,
    required this.text,
    this.query,
    this.matchedIndices,
    this.style,
    this.maxLines,
    this.overflow,
    this.softWrap,
  });

  final String text;
  final String? query;
  final Set<int>? matchedIndices;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;

  @override
  Widget build(BuildContext context) {
    final effectiveQuery = query ?? SettingsSearchScope.queryOf(context);
    final indices = matchedIndices ??
        _collectHighlightIndices(text, effectiveQuery);

    if (indices.isEmpty) {
      return Text(
        text,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
        softWrap: softWrap,
      );
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final highlightColor = isDark
        ? Colors.orange.shade400
        : Colors.orange.shade800;
    final highlightStyle = (style ?? const TextStyle()).copyWith(
      color: highlightColor,
      fontWeight: FontWeight.w700,
      backgroundColor: Colors.orange.withValues(alpha: 0.18),
    );

    final spans = <InlineSpan>[];
    var runStart = 0;
    var runHighlighted = indices.contains(0);
    for (var i = 1; i < text.length; i++) {
      final isHighlighted = indices.contains(i);
      if (isHighlighted != runHighlighted) {
        spans.add(
          TextSpan(
            text: text.substring(runStart, i),
            style: runHighlighted ? highlightStyle : null,
          ),
        );
        runStart = i;
        runHighlighted = isHighlighted;
      }
    }
    spans.add(
      TextSpan(
        text: text.substring(runStart),
        style: runHighlighted ? highlightStyle : null,
      ),
    );

    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: maxLines,
      overflow: overflow ?? TextOverflow.clip,
      softWrap: softWrap,
    );
  }
}


SettingsSearchResult? matchSettingsEntry(
  SettingsSearchEntry entry,
  String query,
) {
  final trimmed = query.trim();
  if (trimmed.isEmpty) return null;

  final titleText = entry.titleKey.tl;
  final subtitleText = entry.subtitleKey?.tl;
  final categoryText = entry.categoryKey.tl;

  final titleMatch = fuzzyMatchText(titleText, trimmed);
  final rawTitleMatch = entry.titleKey != titleText
      ? fuzzyMatchText(entry.titleKey, trimmed)
      : null;
  final subtitleMatch = subtitleText != null
      ? fuzzyMatchText(subtitleText, trimmed)
      : null;
  final rawSubtitleMatch =
      entry.subtitleKey != null && entry.subtitleKey != subtitleText
      ? fuzzyMatchText(entry.subtitleKey!, trimmed)
      : null;
  final categoryMatch = fuzzyMatchText(categoryText, trimmed);
  final rawCategoryMatch = entry.categoryKey != categoryText
      ? fuzzyMatchText(entry.categoryKey, trimmed)
      : null;

  var bestKeywordScore = 0;
  String? bestAliasText;
  Set<int> bestAliasIndices = const <int>{};
  void considerAlias(String candidate, FuzzyMatchResult? match, int weight) {
    if (match == null) return;
    final weighted = match.score * weight;
    if (weighted > bestKeywordScore) {
      bestKeywordScore = weighted;
      bestAliasText = candidate;
      bestAliasIndices = match.matchedIndices;
    }
  }

  considerAlias(entry.titleKey, rawTitleMatch, 2);
  if (entry.subtitleKey != null) {
    considerAlias(entry.subtitleKey!, rawSubtitleMatch, 1);
  }
  for (final kw in entry.keywords) {
    considerAlias(kw, fuzzyMatchText(kw, trimmed), 2);
  }

  var bestScore = 0;
  if (titleMatch != null) {
    bestScore = math.max(bestScore, titleMatch.score * 3);
  }
  if (rawTitleMatch != null) {
    bestScore = math.max(bestScore, rawTitleMatch.score * 2 + 200);
  }
  if (subtitleMatch != null) {
    bestScore = math.max(bestScore, subtitleMatch.score * 2);
  }
  if (rawSubtitleMatch != null) {
    bestScore = math.max(bestScore, rawSubtitleMatch.score + 200);
  }
  if (bestKeywordScore > 0) {
    bestScore = math.max(bestScore, bestKeywordScore + 100);
  }
  if (categoryMatch != null) {
    bestScore = math.max(bestScore, categoryMatch.score);
  }
  if (rawCategoryMatch != null) {
    bestScore = math.max(bestScore, rawCategoryMatch.score);
  }

  final titleIndices = <int>{...?titleMatch?.matchedIndices};
  final subtitleIndices = <int>{...?subtitleMatch?.matchedIndices};
  final categoryIndices = <int>{...?categoryMatch?.matchedIndices};

  // Cross-field multi-token support (e.g. "网络 saf" or "缓存 清理").
  if (bestScore == 0) {
    final tokens = _splitTokens(trimmed.toLowerCase());
    if (tokens.length > 1) {
      final candidateFields = <String>[
        titleText.toLowerCase(),
        entry.titleKey.toLowerCase(),
        if (subtitleText != null) subtitleText.toLowerCase(),
        if (entry.subtitleKey != null) entry.subtitleKey!.toLowerCase(),
        categoryText.toLowerCase(),
        entry.categoryKey.toLowerCase(),
        for (final kw in entry.keywords) kw.toLowerCase(),
      ];
      var crossScore = 0;
      var allTokensMatched = true;
      for (final token in tokens) {
        var tokenBest = 0;
        final titleTok = _matchSingleToken(titleText.toLowerCase(), token);
        if (titleTok != null) {
          titleIndices.addAll(titleTok.matchedIndices);
          tokenBest = math.max(tokenBest, titleTok.score * 2);
        }
        if (subtitleText != null) {
          final subTok = _matchSingleToken(subtitleText.toLowerCase(), token);
          if (subTok != null) {
            subtitleIndices.addAll(subTok.matchedIndices);
            tokenBest = math.max(tokenBest, subTok.score);
          }
        }
        final catTok = _matchSingleToken(categoryText.toLowerCase(), token);
        if (catTok != null) {
          categoryIndices.addAll(catTok.matchedIndices);
          tokenBest = math.max(tokenBest, catTok.score);
        }
        for (final field in candidateFields) {
          final m = _matchSingleToken(field, token);
          if (m != null && m.score > tokenBest) {
            tokenBest = m.score;
          }
        }
        if (tokenBest == 0) {
          allTokensMatched = false;
          break;
        }
        crossScore += tokenBest;
      }
      if (allTokensMatched) {
        bestScore = crossScore;
        if (titleIndices.isEmpty && subtitleIndices.isEmpty) {
          for (final candidate in [entry.titleKey, ...entry.keywords]) {
            final indices = _matchTokensInText(candidate.toLowerCase(), tokens);
            if (indices.isNotEmpty) {
              bestAliasText = candidate;
              bestAliasIndices = indices;
              break;
            }
          }
        }
      }
    }
  }

  if (bestScore <= 0) return null;

  final showAlias = titleIndices.isEmpty && subtitleIndices.isEmpty;
  return SettingsSearchResult(
    entry: entry,
    score: bestScore,
    titleMatches: titleIndices,
    subtitleMatches: subtitleIndices,
    categoryMatches: categoryIndices,
    matchedAlias: showAlias ? bestAliasText : null,
    aliasMatches: showAlias ? bestAliasIndices : const <int>{},
  );
}

List<SettingsSearchResult> searchSettingsEntries(
  String query, {
  bool includeHidden = false,
}) {
  final trimmed = query.trim();
  if (trimmed.isEmpty) return const [];
  final results = <SettingsSearchResult>[];
  for (final entry in kSettingsSearchEntries) {
    if (!includeHidden && !entry.visible) continue;
    final matched = matchSettingsEntry(entry, trimmed);
    if (matched != null) {
      results.add(matched);
    }
  }
  results.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    return a.entry.categoryIndex.compareTo(b.entry.categoryIndex);
  });
  return results;
}
