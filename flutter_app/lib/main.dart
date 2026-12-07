import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

void main() {
  runApp(const IeltsDictApp());
}

enum ReviewFilter { all, unreviewed, due, reviewed }

class IeltsDictApp extends StatelessWidget {
  const IeltsDictApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'IELTS Dictionary & Review',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF5B21B6),
        scaffoldBackgroundColor: const Color(0xFFF6F3FB),
      ),
      home: const DictionaryHomePage(),
    );
  }
}

class ReviewProgress {
  final int reviewCount;
  final DateTime? lastReviewedAt;
  final DateTime? nextReviewAt;

  const ReviewProgress({
    this.reviewCount = 0,
    this.lastReviewedAt,
    this.nextReviewAt,
  });

  bool get isDue {
    if (nextReviewAt == null) return true;
    return !DateTime.now().isBefore(nextReviewAt!);
  }

  String get stageLabel {
    if (reviewCount == 0) return 'New';
    if (reviewCount < 3) return 'Learning';
    return 'Solid';
  }

  ReviewProgress recordReview({required bool remembered}) {
    final nextCount = reviewCount + 1;
    final now = DateTime.now();

    Duration interval;
    if (!remembered) {
      interval = const Duration(hours: 4);
    } else if (nextCount == 1) {
      interval = const Duration(days: 1);
    } else if (nextCount == 2) {
      interval = const Duration(days: 3);
    } else if (nextCount == 3) {
      interval = const Duration(days: 7);
    } else {
      interval = const Duration(days: 14);
    }

    return ReviewProgress(
      reviewCount: nextCount,
      lastReviewedAt: now,
      nextReviewAt: now.add(interval),
    );
  }

  Map<String, dynamic> toJson() => {
        'reviewCount': reviewCount,
        'lastReviewedAt': lastReviewedAt?.toIso8601String(),
        'nextReviewAt': nextReviewAt?.toIso8601String(),
      };

  factory ReviewProgress.fromJson(Map<String, dynamic> json) {
    return ReviewProgress(
      reviewCount: (json['reviewCount'] as int?) ?? 0,
      lastReviewedAt: json['lastReviewedAt'] != null
          ? DateTime.tryParse(json['lastReviewedAt'].toString())
          : null,
      nextReviewAt: json['nextReviewAt'] != null
          ? DateTime.tryParse(json['nextReviewAt'].toString())
          : null,
    );
  }
}

class VocabCard {
  final String w;
  final String ipa;
  final String cefr;
  final bool awl;
  final List<String> famWords;
  final List<String> collocations;
  final List<Map<String, dynamic>> senses;
  final bool isCustom;

  VocabCard({
    required this.w,
    required this.ipa,
    required this.cefr,
    required this.awl,
    required this.famWords,
    required this.collocations,
    required this.senses,
    this.isCustom = false,
  });

  String get key => w.trim().toLowerCase();

  factory VocabCard.fromJson(Map<String, dynamic> json, {bool isCustom = false}) {
    final rawFam = (json['fam'] as List?) ?? [];
    final famList = rawFam
        .map((e) => e is Map ? (e['w'] ?? '').toString() : e.toString())
        .where((s) => s.trim().isNotEmpty)
        .toList();

    final rawColloc = (json['collocations'] as List?) ?? [];
    final collocList = rawColloc
        .map((e) => e.toString().trim())
        .where((s) => s.isNotEmpty)
        .toList();

    return VocabCard(
      w: (json['w'] ?? '').toString().trim(),
      ipa: (json['ipa'] ?? '').toString().trim(),
      cefr: (json['cefr'] ?? '').toString().trim(),
      awl: json['awl'] == true,
      famWords: famList,
      collocations: collocList,
      senses: ((json['senses'] as List?) ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      isCustom: isCustom,
    );
  }

  Map<String, dynamic> toJson() => {
        'w': w,
        'ipa': ipa,
        'cefr': cefr,
        'awl': awl,
        'fam': famWords.map((x) => {'w': x, 'pos': ''}).toList(),
        'collocations': collocations,
        'senses': senses,
      };

  bool matchesQuery(String q) {
    if (q.isEmpty) return true;
    if (w.toLowerCase().contains(q)) return true;
    if (famWords.any((f) => f.toLowerCase().contains(q))) return true;
    if (collocations.any((c) => c.toLowerCase().contains(q))) return true;

    for (final s in senses) {
      final d = (s['d'] ?? '').toString().toLowerCase();
      final p = (s['p'] ?? '').toString().toLowerCase();
      final ep = (s['ep'] ?? '').toString().toLowerCase();
      if (d.contains(q) || p.contains(q) || ep.contains(q)) return true;

      final syns = ((s['syn'] as List?) ?? []).map((x) => x.toString().toLowerCase());
      if (syns.any((syn) => syn.contains(q))) return true;
    }
    return false;
  }
}

class DictionaryHomePage extends StatefulWidget {
  const DictionaryHomePage({super.key});

  @override
  State<DictionaryHomePage> createState() => _DictionaryHomePageState();
}

class _DictionaryHomePageState extends State<DictionaryHomePage> {
  final TextEditingController _searchController = TextEditingController();
  final FlutterTts _tts = FlutterTts();

  List<VocabCard> _packCards = [];
  List<VocabCard> _customCards = [];
  Map<String, ReviewProgress> _progressMap = {};
  VocabCard? _onlinePreview;

  bool _isLoading = true;
  bool _isSearchingOnline = false;
  bool _reviewMode = false;

  /// 0 = فقط کلمه، 1 = تعریف و مثال، 2 = همه‌چیز (هم‌معنی، هم‌آیند، فارسی)
  int _revealStep = 0;
  int _reviewIndex = 0;
  int _sessionCompleted = 0;
  String _accent = 'en-GB';
  ReviewFilter _filter = ReviewFilter.all;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _initTts();
    _loadData();
    _searchController.addListener(_onSearchChanged);
  }

  Future<void> _initTts() async {
    await _tts.setLanguage(_accent);
    await _tts.setSpeechRate(0.48);
  }

  Future<void> _speak(String text, {double rate = 0.48}) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    await _tts.stop();
    await _tts.setLanguage(_accent);
    await _tts.setSpeechRate(rate);
    await _tts.speak(clean);
  }

  Future<File> _customFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/custom_ielts_words.json');
  }

  Future<File> _progressFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/review_progress.json');
  }

  Future<void> _loadData() async {
    List<VocabCard> pack = [];
    try {
      final rawAsset = await DefaultAssetBundle.of(context).loadString('assets/ielts-pack.json');
      final decoded = jsonDecode(rawAsset);
      if (decoded is List) {
        pack = decoded
            .map((e) => VocabCard.fromJson(Map<String, dynamic>.from(e as Map), isCustom: false))
            .where((c) => c.w.isNotEmpty)
            .toList();
      }
    } catch (_) {
      pack = [];
    }

    List<VocabCard> custom = [];
    try {
      final file = await _customFile();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is List) {
          custom = decoded
              .map((e) => VocabCard.fromJson(Map<String, dynamic>.from(e as Map), isCustom: true))
              .where((c) => c.w.isNotEmpty)
              .toList();
        }
      }
    } catch (_) {
      custom = [];
    }

    Map<String, ReviewProgress> progMap = {};
    try {
      final pFile = await _progressFile();
      if (await pFile.exists()) {
        final decoded = jsonDecode(await pFile.readAsString());
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            if (entry.value is Map) {
              progMap[entry.key.toString().toLowerCase()] =
                  ReviewProgress.fromJson(Map<String, dynamic>.from(entry.value as Map));
            }
          }
        }
      }
    } catch (_) {
      progMap = {};
    }

    if (!mounted) return;
    setState(() {
      _packCards = pack;
      _customCards = custom;
      _progressMap = progMap;
      _isLoading = false;
    });
  }

  Future<void> _saveCustomCards() async {
    final file = await _customFile();
    await file.writeAsString(jsonEncode(_customCards.map((c) => c.toJson()).toList()), flush: true);
  }

  Future<void> _saveProgress() async {
    final file = await _progressFile();
    final encoded = _progressMap.map((k, v) => MapEntry(k, v.toJson()));
    await file.writeAsString(jsonEncode(encoded), flush: true);
  }

  List<VocabCard> _allCards() {
    final map = <String, VocabCard>{};
    for (final c in _packCards) {
      map[c.key] = c;
    }
    for (final c in _customCards) {
      map[c.key] = c;
    }
    return map.values.toList();
  }

  ReviewProgress _progressFor(VocabCard card) {
    return _progressMap[card.key] ?? const ReviewProgress();
  }

  bool _matchesReviewFilter(VocabCard card, ReviewFilter filter) {
    final prog = _progressFor(card);
    switch (filter) {
      case ReviewFilter.all:
        return true;
      case ReviewFilter.unreviewed:
        return prog.reviewCount == 0;
      case ReviewFilter.due:
        return prog.isDue;
      case ReviewFilter.reviewed:
        return prog.reviewCount > 0;
    }
  }

  List<VocabCard> _filteredCards(List<VocabCard> all, String q) {
    return all
        .where((c) => _matchesReviewFilter(c, _filter) && c.matchesQuery(q))
        .toList();
  }

  List<VocabCard> _reviewQueue() {
    final all = _allCards();
    final due = all.where((c) => _progressFor(c).isDue).toList()
      ..sort((a, b) => _progressFor(a).reviewCount.compareTo(_progressFor(b).reviewCount));
    if (due.isNotEmpty) return due;
    return List<VocabCard>.from(all)
      ..sort((a, b) => _progressFor(a).reviewCount.compareTo(_progressFor(b).reviewCount));
  }

  Future<void> _markReviewed(VocabCard card, {required bool remembered}) async {
    final current = _progressFor(card);
    final updated = current.recordReview(remembered: remembered);
    setState(() {
      _progressMap[card.key] = updated;
      _revealStep = 0;
      _sessionCompleted += 1;
      final queueLen = _reviewQueue().length;
      if (queueLen == 0) {
        _reviewIndex = 0;
      } else {
        _reviewIndex = (_reviewIndex + 1) % queueLen;
      }
    });
    await _saveProgress();
  }

  void _onSearchChanged() {
    final q = _searchController.text.trim().toLowerCase();
    _debounce?.cancel();

    setState(() {
      _onlinePreview = null;
      _isSearchingOnline = false;
    });

    if (q.isEmpty || _reviewMode) return;

    final localMatches = _allCards().where((c) => c.matchesQuery(q)).toList();
    if (localMatches.isNotEmpty) return;

    _debounce = Timer(const Duration(milliseconds: 500), () {
      _lookupOnline(q);
    });
  }

  Future<void> _lookupOnline(String word) async {
    if (!RegExp(r"^[a-zA-Z\s'-]{2,45}$").hasMatch(word)) return;
    setState(() => _isSearchingOnline = true);

    try {
      final uri = Uri.parse('https://api.dictionaryapi.dev/api/v2/entries/en/${Uri.encodeComponent(word)}');
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is List && decoded.isNotEmpty) {
          final entry = Map<String, dynamic>.from(decoded.first as Map);
          final card = _mapOnlineEntry(word, entry);
          if (mounted && _searchController.text.trim().toLowerCase() == word) {
            setState(() {
              _onlinePreview = card;
              _isSearchingOnline = false;
            });
            return;
          }
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() => _isSearchingOnline = false);
    }
  }

  VocabCard _mapOnlineEntry(String word, Map<String, dynamic> entry) {
    String ipa = (entry['phonetic'] ?? '').toString().trim();
    final phonetics = (entry['phonetics'] as List?) ?? [];
    for (final p in phonetics) {
      if (p is Map) {
        final t = (p['text'] ?? '').toString().trim();
        if (t.isNotEmpty) {
          ipa = t;
          break;
        }
      }
    }

    final senses = <Map<String, dynamic>>[];
    final meanings = (entry['meanings'] as List?) ?? [];
    for (final m in meanings) {
      if (m is! Map) continue;
      final pos = (m['partOfSpeech'] ?? 'other').toString();
      final defs = (m['definitions'] as List?) ?? [];
      for (final d in defs.take(2)) {
        if (d is! Map) continue;
        final defText = (d['definition'] ?? '').toString().trim();
        if (defText.isEmpty) continue;
        final syns = ((d['synonyms'] as List?) ?? []).map((x) => x.toString()).take(4).toList();
        final ants = ((d['antonyms'] as List?) ?? []).map((x) => x.toString()).take(3).toList();
        senses.add({
          'pos': pos,
          'gram': '',
          'd': defText,
          'e': (d['example'] ?? '').toString().trim(),
          'p': '',
          'ep': '',
          'syn': syns,
          'ant': ants,
          'prep': <String>[],
          'sep': '',
        });
      }
      if (senses.length >= 4) break;
    }

    return VocabCard(
      w: (entry['word'] ?? word).toString().trim(),
      ipa: ipa,
      cefr: '',
      awl: false,
      famWords: const [],
      collocations: const [],
      senses: senses,
      isCustom: false,
    );
  }

  Future<void> _addPreviewToCollection() async {
    final preview = _onlinePreview;
    if (preview == null) return;
    final savedCard = VocabCard(
      w: preview.w,
      ipa: preview.ipa,
      cefr: preview.cefr,
      awl: preview.awl,
      famWords: preview.famWords,
      collocations: preview.collocations,
      senses: preview.senses,
      isCustom: true,
    );

    setState(() {
      _customCards.removeWhere((c) => c.key == savedCard.key);
      _customCards.add(savedCard);
      _onlinePreview = null;
    });
    await _saveCustomCards();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchController.text.trim().toLowerCase();
    final all = _allCards();
    final filtered = _filteredCards(all, q);

    return Scaffold(
      appBar: AppBar(
        title: Text(_reviewMode ? 'حالت مرور نظام‌مند' : 'دیکشنری آیلتس'),
        actions: [
          TextButton.icon(
            onPressed: () {
              setState(() {
                _reviewMode = !_reviewMode;
                _reviewIndex = 0;
                _revealStep = 0;
                if (_reviewMode) _sessionCompleted = 0;
              });
            },
            icon: Icon(_reviewMode ? Icons.list_alt : Icons.school),
            label: Text(_reviewMode ? 'فهرست/جستجو' : 'شروع مرور'),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: DropdownButton<String>(
              value: _accent,
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 'en-GB', child: Text('UK (en-GB)')),
                DropdownMenuItem(value: 'en-US', child: Text('US (en-US)')),
              ],
              onChanged: (val) {
                if (val != null) setState(() => _accent = val);
              },
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _reviewMode
                    ? _buildReviewView()
                    : _buildBrowseAndSearchView(all, filtered, q),
          ),
        ),
      ),
    );
  }

  Widget _buildReviewView() {
    final queue = _reviewQueue();
    if (queue.isEmpty) {
      return const Center(child: Text('واژه‌ای برای مرور وجود ندارد.'));
    }

    final safeIndex = _reviewIndex % queue.length;
    final card = queue[safeIndex];
    final prog = _progressFor(card);
    final progressRatio = ((safeIndex + 1) / queue.length).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: progressRatio,
            minHeight: 7,
            backgroundColor: const Color(0xFFEDE9FE),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'کارت ${safeIndex + 1} از ${queue.length} • مرورشده در این نوبت: $_sessionCompleted',
              textDirection: TextDirection.rtl,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
            Text(
              'مرور این واژه: ${prog.reviewCount} بار (${prog.stageLabel})',
              textDirection: TextDirection.rtl,
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF5B21B6), fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: SingleChildScrollView(
            child: _buildFlashcardStage(card, prog),
          ),
        ),
        const SizedBox(height: 12),
        if (_revealStep < 2)
          FilledButton.icon(
            onPressed: () => setState(() => _revealStep += 1),
            icon: const Icon(Icons.visibility),
            label: Text(
              _revealStep == 0
                  ? 'مرحله ۱: نمایش تعریف و مثال'
                  : 'مرحله ۲: نمایش هم‌معنی‌ها و ترجمه',
            ),
          )
        else
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _markReviewed(card, remembered: false),
                  icon: const Icon(Icons.replay),
                  label: const Text('سخت بود (مرور زودتر)'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _markReviewed(card, remembered: true),
                  icon: const Icon(Icons.check),
                  label: const Text('بلد بودم (ثبت مرور)'),
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildFlashcardStage(VocabCard card, ReviewProgress prog) {
    Color stageColor;
    if (prog.reviewCount == 0) {
      stageColor = const Color(0xFFEDE9FE);
    } else if (prog.reviewCount < 3) {
      stageColor = const Color(0xFFF3E8FF);
    } else {
      stageColor = const Color(0xFFE9D5FF);
    }

    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: stageColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          card.w,
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF4C1D95),
                          ),
                        ),
                        IconButton.filled(
                          icon: const Icon(Icons.volume_up, size: 18),
                          tooltip: 'Listen',
                          onPressed: () => _speak(card.w, rate: 0.48),
                        ),
                        OutlinedButton(
                          onPressed: () => _speak(card.w, rate: 0.34),
                          child: const Text('Slow', style: TextStyle(fontSize: 12)),
                        ),
                        if (card.ipa.isNotEmpty)
                          Text(card.ipa, style: const TextStyle(color: Colors.black87, fontSize: 14)),
                        if (card.cefr.isNotEmpty)
                          Chip(label: Text(card.cefr), visualDensity: VisualDensity.compact),
                        if (card.awl)
                          const Chip(label: Text('AWL'), visualDensity: VisualDensity.compact),
                      ],
                    ),
                    if (_revealStep == 0) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Try recalling the meaning, part of speech, and an IELTS example before revealing.',
                        style: TextStyle(color: Colors.black54, fontSize: 13.5),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_revealStep >= 1) ...[
              const SizedBox(height: 14),
              ...card.senses.map((s) {
                final pos = (s['pos'] ?? '').toString();
                final d = (s['d'] ?? '').toString();
                final e = (s['e'] ?? '').toString();
                final p = (s['p'] ?? '').toString();
                final ep = (s['ep'] ?? '').toString();
                final syns = ((s['syn'] as List?) ?? []).map((x) => x.toString()).toList();

                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFAF8FF),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (pos.isNotEmpty)
                                Text(
                                  pos.toUpperCase(),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF5B21B6),
                                  ),
                                ),
                              const SizedBox(height: 4),
                              Text(d, style: const TextStyle(fontSize: 15)),
                              if (e.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.play_arrow, size: 18),
                                      tooltip: 'Example audio',
                                      onPressed: () => _speak(e, rate: 0.48),
                                    ),
                                    Expanded(
                                      child: Text(
                                        e,
                                        style: const TextStyle(fontStyle: FontStyle.italic, color: Colors.black87),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              if (_revealStep >= 2 && syns.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: syns
                                      .map((syn) => Chip(
                                            label: Text('syn: $syn', style: const TextStyle(fontSize: 11.5)),
                                            visualDensity: VisualDensity.compact,
                                          ))
                                      .toList(),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (_revealStep >= 2 && (p.isNotEmpty || ep.isNotEmpty)) ...[
                          const Divider(height: 16),
                          Directionality(
                            textDirection: TextDirection.rtl,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (p.isNotEmpty) Text(p, style: const TextStyle(fontSize: 13.5)),
                                if (ep.isNotEmpty)
                                  Text(ep, style: const TextStyle(fontSize: 13, color: Colors.black54)),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildReviewFilterBar(List<VocabCard> all) {
    final unreviewedCount = all.where((c) => _progressFor(c).reviewCount == 0).length;
    final dueCount = all.where((c) => _progressFor(c).isDue).length;
    final reviewedCount = all.where((c) => _progressFor(c).reviewCount > 0).length;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            ChoiceChip(
              label: Text('همه (${all.length})'),
              selected: _filter == ReviewFilter.all,
              onSelected: (_) => setState(() => _filter = ReviewFilter.all),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: Text('مرورنشده ($unreviewedCount)'),
              selected: _filter == ReviewFilter.unreviewed,
              onSelected: (_) => setState(() => _filter = ReviewFilter.unreviewed),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: Text('نیازمند مرور ($dueCount)'),
              selected: _filter == ReviewFilter.due,
              onSelected: (_) => setState(() => _filter = ReviewFilter.due),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: Text('مرورشده ($reviewedCount)'),
              selected: _filter == ReviewFilter.reviewed,
              onSelected: (_) => setState(() => _filter = ReviewFilter.reviewed),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBrowseAndSearchView(List<VocabCard> all, List<VocabCard> filtered, String q) {
    final reviewedCount = all.where((c) => _progressFor(c).reviewCount > 0).length;

    return Column(
      children: [
        TextField(
          controller: _searchController,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            hintText: 'Search word, family, collocation, synonym, or meaning...',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () => _searchController.clear(),
                  )
                : null,
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 10),
        _buildReviewFilterBar(all),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'نمایش ${filtered.length} از ${all.length} واژه • مرورشده: $reviewedCount',
              textDirection: TextDirection.rtl,
              style: const TextStyle(fontSize: 12.5, color: Colors.black54),
            ),
            if (_isSearchingOnline)
              const Text(
                'جستجوی آنلاین...',
                textDirection: TextDirection.rtl,
                style: TextStyle(fontSize: 12.5, color: Color(0xFF5B21B6)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _buildListContent(filtered, q),
        ),
      ],
    );
  }

  Widget _buildListContent(List<VocabCard> filtered, String q) {
    if (filtered.isNotEmpty) {
      return ListView.builder(
        itemCount: filtered.length,
        itemBuilder: (context, index) => _buildBrowseCard(filtered[index], isOnlinePreview: false),
      );
    }

    if (_onlinePreview != null) {
      return ListView(
        children: [_buildBrowseCard(_onlinePreview!, isOnlinePreview: true)],
      );
    }

    return Center(
      child: Text(
        q.isEmpty ? 'واژه‌ای در این فیلتر وجود ندارد.' : 'نتیجه‌ای برای «$q» پیدا نشد.',
        textDirection: TextDirection.rtl,
      ),
    );
  }

  Widget _buildBrowseCard(VocabCard card, {required bool isOnlinePreview}) {
    final prog = _progressFor(card);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: isOnlinePreview ? const Color(0xFFFAF5FF) : Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isOnlinePreview)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'در لیست محلی پیدا نشد — نتیجه از دیکشنری آنلاین:',
                  textDirection: TextDirection.rtl,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF5B21B6)),
                ),
              ),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    card.w,
                    style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold, color: Color(0xFF5B21B6)),
                  ),
                  IconButton.filledTonal(
                    icon: const Icon(Icons.volume_up, size: 18),
                    tooltip: 'Listen',
                    onPressed: () => _speak(card.w),
                  ),
                  if (card.ipa.isNotEmpty)
                    Text(card.ipa, style: const TextStyle(color: Colors.black54)),
                  Chip(
                    label: Text('Reviewed: ${prog.reviewCount}x'),
                    visualDensity: VisualDensity.compact,
                  ),
                  if (card.cefr.isNotEmpty)
                    Chip(label: Text(card.cefr), visualDensity: VisualDensity.compact),
                  if (card.awl)
                    const Chip(label: Text('AWL'), visualDensity: VisualDensity.compact),
                  if (card.isCustom)
                    const Chip(label: Text('Added'), visualDensity: VisualDensity.compact),
                  if (isOnlinePreview)
                    ElevatedButton.icon(
                      onPressed: _addPreviewToCollection,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('افزودن به مجموعه'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            ...card.senses.map((s) {
              final pos = (s['pos'] ?? '').toString();
              final d = (s['d'] ?? '').toString();
              final e = (s['e'] ?? '').toString();
              final p = (s['p'] ?? '').toString();
              final ep = (s['ep'] ?? '').toString();
              final syns = ((s['syn'] as List?) ?? []).map((x) => x.toString()).toList();

              return Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Divider(height: 1),
                    const SizedBox(height: 8),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (pos.isNotEmpty)
                            Text(
                              pos.toUpperCase(),
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF5B21B6),
                              ),
                            ),
                          Text(d, style: const TextStyle(fontSize: 14.5)),
                          if (e.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.play_arrow, size: 18),
                                  tooltip: 'Example audio',
                                  onPressed: () => _speak(e),
                                ),
                                Expanded(
                                  child: Text(
                                    e,
                                    style: const TextStyle(fontStyle: FontStyle.italic, color: Colors.black87),
                                  ),
                                ),
                              ],
                            ),
                          ],
                          if (syns.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: syns
                                  .map((syn) => Chip(
                                        label: Text('syn: $syn', style: const TextStyle(fontSize: 11.5)),
                                        visualDensity: VisualDensity.compact,
                                      ))
                                  .toList(),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (p.isNotEmpty || ep.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Directionality(
                        textDirection: TextDirection.rtl,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (p.isNotEmpty) Text(p, style: const TextStyle(fontSize: 13.5)),
                            if (ep.isNotEmpty)
                              Text(ep, style: const TextStyle(fontSize: 13, color: Colors.black54)),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}
