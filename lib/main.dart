import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:archive/archive.dart';
import 'package:record/record.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:xml/xml.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:dart_quill_delta/dart_quill_delta.dart' as delta;
import 'package:flutter_quill_extensions/flutter_quill_extensions.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'models/note.dart';
import 'models/trash_entry.dart';
import 'data/notebook_repository.dart';
import 'widgets/home_widget_sync.dart';
import 'screens/theme_dialogs.dart';
import 'screens/page_display_settings_page.dart';
import 'screens/structure_manager_page.dart';
import 'screens/widget_settings_page.dart';
import 'screens/trash_page.dart';
import 'widgets/app_background_layer.dart';
import 'widgets/note_image_embed_builder.dart';

const String _quillNoteMarker = '__quill_note_v1__';
const String _legacyRichNoteMarker = '__rich_note_v1__';

/// Prevents horizontal drag gestures from moving/scrolling toolbar controls.
/// Taps remain enabled; only drag-to-scroll is disabled within toolbar buttons.
class _NoDragToolbarScrollBehavior extends MaterialScrollBehavior {
  const _NoDragToolbarScrollBehavior();

  @override
  Set<ui.PointerDeviceKind> get dragDevices => const <ui.PointerDeviceKind>{};
}


List<Map<String, dynamic>> _decodeNoteBlocks(String body) {
  final value = body.startsWith(_legacyRichNoteMarker)
      ? body.substring(_legacyRichNoteMarker.length)
      : body;
  try {
    final decoded = jsonDecode(value);
    if (decoded is List) {
      return decoded.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
    }
  } catch (_) {}
  if (body.startsWith(_quillNoteMarker)) {
    try {
      final delta = jsonDecode(body.substring(_quillNoteMarker.length)) as List;
      return delta.map((raw) {
        final op = Map<String, dynamic>.from(raw as Map);
        final insert = op['insert'];
        if (insert is Map && insert['image'] is String) {
          return <String, dynamic>{'type': 'image', 'path': insert['image'] as String};
        }
        return <String, dynamic>{'type': 'text', 'text': insert is String ? insert : ''};
      }).toList();
    } catch (_) {}
  }
  return body.isEmpty ? <Map<String, dynamic>>[] : <Map<String, dynamic>>[{'type': 'text', 'text': body}];
}

String _notePlainText(String body) {
  if (body.startsWith(_quillNoteMarker)) {
    try {
      final delta = jsonDecode(body.substring(_quillNoteMarker.length)) as List;
      final document = quill.Document.fromJson(delta);
      return document.toPlainText().trim();
    } catch (_) {}
  }
  return _decodeNoteBlocks(body)
      .where((block) => block['type'] == 'text')
      .map((block) => block['text'] as String? ?? '')
      .join('\n')
      .trim();
}

String _duplicateKey(String value) => value
    .trim()
    .toLowerCase()
    .replaceAll('ي', 'ی')
    .replaceAll('ك', 'ک')
    .replaceAll('\u0640', '')
    .replaceAll('\u200c', '')
    .replaceAll(RegExp(r'[\u064B-\u065F\u0670]'), '')
    .replaceAll(RegExp(r'\s+'), ' ');

List<String> _noteTextSegments(String body) {
  const separator = '__DUPLICATE_NOTE_SECTION__';
  final stream = StringBuffer();
  if (body.startsWith(_quillNoteMarker)) {
    try {
      final operations = jsonDecode(body.substring(_quillNoteMarker.length)) as List;
      for (final raw in operations) {
        final operation = Map<String, dynamic>.from(raw as Map);
        final insert = operation['insert'];
        if (insert is String) {
          stream.write(insert);
        } else if (insert is Map && insert['horizontalRule'] == true) {
          stream.write('\n$separator\n');
        } else if (insert is Map) {
          stream.write('\n');
        }
      }
    } catch (_) {
      stream.write(_notePlainText(body));
    }
  } else if (body.startsWith(_legacyRichNoteMarker)) {
    for (final block in _decodeNoteBlocks(body)) {
      final type = block['type'];
      if (type == 'text') {
        stream.write(block['text'] as String? ?? '');
      } else if (type == 'horizontalRule' || type == 'divider' || type == 'separator') {
        stream.write('\n$separator\n');
      } else if (type == 'image') {
        stream.write('\n');
      }
    }
  } else {
    stream.write(body);
  }

  return stream.toString()
      .split(RegExp(r'^[ \t]*-{5,}[ \t]*\r?$|__DUPLICATE_NOTE_SECTION__', multiLine: true))
      .map((segment) => segment.trim())
      .where((segment) => segment.isNotEmpty)
      .toList();
}

bool _noteContainsExactText(String body, String normalizedText) {
  if (normalizedText.isEmpty) return false;
  if (_duplicateKey(_notePlainText(body)) == normalizedText) return true;
  return _noteTextSegments(body)
      .any((segment) => _duplicateKey(segment) == normalizedText);
}

int _noteWordCount(String body) {
  final plainText = _notePlainText(body).trim();
  if (plainText.isEmpty) return 0;
  return plainText.split(RegExp(r'[\s\u200c]+')).where((word) => word.isNotEmpty).length;
}

class _SmartQuoteCandidate {
  final Note note;
  final String text;
  const _SmartQuoteCandidate(this.note, this.text);
}

/// Extracts non-empty smart-card sections beginning after a text divider or
/// a Quill horizontal-rule embed. Notes without dividers keep the old preview.
List<String> _smartQuoteSegments(String body) {
  final stream = StringBuffer();
  if (body.startsWith(_quillNoteMarker)) {
    try {
      final operations = jsonDecode(body.substring(_quillNoteMarker.length)) as List;
      for (final raw in operations) {
        final operation = Map<String, dynamic>.from(raw as Map);
        final insert = operation['insert'];
        if (insert is String) {
          stream.write(insert);
        } else if (insert is Map && insert['horizontalRule'] == true) {
          stream.write('\n__SMART_QUOTE_HR_SEPARATOR__\n');
        } else if (insert is Map) {
          stream.write('\n');
        }
      }
    } catch (_) {
      stream.write(_notePlainText(body));
    }
  } else if (body.startsWith(_legacyRichNoteMarker)) {
    for (final block in _decodeNoteBlocks(body)) {
      final type = block['type'];
      if (type == 'text') {
        stream.write(block['text'] as String? ?? '');
      } else if (type == 'horizontalRule' || type == 'divider' || type == 'separator') {
        stream.write('\n__SMART_QUOTE_HR_SEPARATOR__\n');
      } else if (type == 'image') {
        stream.write('\n');
      }
    }
  } else {
    stream.write(body);
  }

  final content = stream.toString();
  final separatorPattern = RegExp(
    r'^[ \t]*-{5,}[ \t]*\r?$|__SMART_QUOTE_HR_SEPARATOR__',
    multiLine: true,
  );
  final separators = separatorPattern.allMatches(content).toList();
  if (separators.isEmpty) {
    final preview = _notePlainText(body).split(RegExp(r'[\r\n]')).first.trim();
    return preview.isEmpty ? const <String>[] : <String>[preview];
  }

  final segments = <String>[];
  for (var index = 0; index < separators.length; index++) {
    final start = separators[index].end;
    final end = index + 1 < separators.length ? separators[index + 1].start : content.length;
    final segment = content.substring(start, end).trim();
    if (segment.isNotEmpty) segments.add(segment);
  }
  return segments;
}

int _noteImageCount(Note note) {
  final embeddedImages = _decodeNoteBlocks(note.body)
      .where((block) => block['type'] == 'image')
      .length;
  return note.images.length + embeddedImages;
}

/// Estimates printed pages from the note's text and images.
/// The editor currently has no layout-measurement pagination engine, so this
/// stable estimate avoids claiming pixel-perfect page breaks.
int _notePageCount(Note note) {
  final plainText = _notePlainText(note.body).trim();
  final wordCount = _noteWordCount(note.body);
  final imageCount = _noteImageCount(note);
  if (plainText.isEmpty && imageCount == 0) return 1;

  // A typical A4 page holds roughly 350 words at the default editor scale.
  // Images are counted as a fraction of a page because their rendered sizes vary.
  final pageUnits = (wordCount / 350) + (imageCount * 0.35);
  return pageUnits.ceil().clamp(1, 999).toInt();
}

String _formatNoteCardDate(DateTime value) {
  final now = DateTime.now();
  final edited = value.toLocal();
  final elapsed = now.difference(edited);

  if (elapsed.isNegative || elapsed.inSeconds < 60) return 'همین الان';
  if (elapsed.inMinutes < 60) return '${_toPersianDigits(elapsed.inMinutes)} دقیقه قبل';
  if (elapsed.inHours < 24) return '${_toPersianDigits(elapsed.inHours)} ساعت قبل';
  if (elapsed.inDays < 30) return '${_toPersianDigits(elapsed.inDays)} روز قبل';

  var months = (now.year - edited.year) * 12 + now.month - edited.month;
  DateTime monthAnchor(int count) {
    final targetMonth = edited.month + count;
    final year = edited.year + (targetMonth - 1) ~/ 12;
    final month = (targetMonth - 1) % 12 + 1;
    final lastDay = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, edited.day > lastDay ? lastDay : edited.day,
        edited.hour, edited.minute, edited.second);
  }

  if (monthAnchor(months).isAfter(now)) months--;
  final remainingDays = now.difference(monthAnchor(months)).inDays;
  if (remainingDays > 0) {
    return '${_toPersianDigits(months)} ماه و ${_toPersianDigits(remainingDays)} روز قبل';
  }
  return '${_toPersianDigits(months)} ماه قبل';
}

String _toPersianDigits(int number) {
  const digits = '۰۱۲۳۴۵۶۷۸۹';
  return number.toString().replaceAllMapped(
    RegExp(r'[0-9]'),
    (match) => digits[int.parse(match.group(0)!)],
  );
}

final ValueNotifier<String> appInterfaceFontFamily = ValueNotifier<String>('Estedad');
final ValueNotifier<String> appThemeName = ValueNotifier<String>('دودی');

ThemeData _buildAppTheme(String preset, String fontFamily) {
  final isWhite = preset == 'سفید';
  final isBlack = preset == 'سیاه';
  final isSilver = preset == 'نقره‌ای';
  final background = isWhite
      ? const Color(0xFFF9FAFB)
      : isBlack
          ? const Color(0xFF101114)
          : isSilver
              ? const Color(0xFFE1E4E8)
              : const Color(0xFF292D32);
  final surface = isWhite
      ? Colors.white
      : isBlack
          ? const Color(0xFF1A1C20)
          : isSilver
              ? const Color(0xFFF0F2F5)
              : const Color(0xFF363B41);
  final foreground = (isBlack || preset == 'دودی')
      ? const Color(0xFFF0F1F3)
      : const Color(0xFF202327);
  final primary = isWhite
      ? const Color(0xFF41464D)
      : isBlack
          ? const Color(0xFFB8BEC7)
          : isSilver
              ? const Color(0xFF68717C)
              : const Color(0xFFB7BEC7);
  final appBarBackground = isWhite
      ? const Color(0xFFF1F3F5)
      : isBlack
          ? const Color(0xFF08090B)
          : isSilver
              ? const Color(0xFFC8CDD4)
              : const Color(0xFF171A1E);
  return ThemeData(
    useMaterial3: true,
    fontFamily: fontFamily,
    colorScheme: ColorScheme.fromSeed(
      seedColor: primary,
      brightness: (isBlack || preset == 'دودی') ? Brightness.dark : Brightness.light,
    ).copyWith(
      primary: primary,
      onPrimary: (isBlack || preset == 'دودی') ? const Color(0xFF17191C) : Colors.white,
      secondary: isSilver ? const Color(0xFF929BA6) : const Color(0xFF9DA3AA),
      onSecondary: const Color(0xFF202327),
      surface: surface,
    ),
    scaffoldBackgroundColor: Colors.transparent,
    extensions: <ThemeExtension<dynamic>>[AppBackgroundTheme(background)],
    appBarTheme: AppBarTheme(
      backgroundColor: appBarBackground,
      foregroundColor: foreground,
      elevation: 0,
      iconTheme: IconThemeData(color: foreground),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: primary,
      foregroundColor: (isBlack || preset == 'دودی') ? const Color(0xFF17191C) : Colors.white,
      elevation: 5,
    ),
  );
}

void main() => runApp(const NotebookApp());
class NotebookApp extends StatelessWidget {
  const NotebookApp({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: appInterfaceFontFamily,
    builder: (context, interfaceFont, _) => ValueListenableBuilder<String>(
      valueListenable: appThemeName,
      builder: (context, selectedTheme, _) => MaterialApp(
    debugShowCheckedModeBanner: false, title: 'دفترچه اشتباهات',
    theme: _buildAppTheme(selectedTheme, interfaceFont),
    localizationsDelegates: [...GlobalMaterialLocalizations.delegates, quill.FlutterQuillLocalizations.delegate],
    supportedLocales: const [Locale('fa'), Locale('en')],
    // Legacy Flutter-based dependencies still need this migration bridge.
    builder: (context, child) => AppBackgroundLayer(
      // ignore: deprecated_member_use
      child: MaterialUiCompatibilityBridge(child: child!),
    ),
    home: const NotesPage(),
      ),
    ),
  );
}







class NotesPage extends StatefulWidget {
  const NotesPage({super.key});
  @override
  State<NotesPage> createState() => _NotesPageState();
}
class _NotesPageState extends State<NotesPage> with WidgetsBindingObserver {
  final NotebookRepository repository = NotebookRepository();
  final notes=<Note>[];
  final themes=<NoteTheme>[];
  final folders=<NoteFolder>[];
  final trashEntries=<TrashEntry>[];
  final search=TextEditingController();
  final AudioPlayer noteAudioPlayer = AudioPlayer();
  String? currentlyPlayingAudio;
  String? selectedFolderId;
  bool showUnfiledOnly = true;
  bool showAllNotes = false;
  bool loading=true;
  Note? featuredNote;
  String featuredText = '';
  final customFonts=<String, String>{};
  final randomThemeNames=<String>{};
  final pinnedNoteIds=<String>{};
  final pinnedFolderIds=<String>{};
  final Set<String> _selectedNoteIds = <String>{};
  Timer? _noteHoldTimer;
  String? _revealedNoteMenuId;
  bool _noteHoldTriggered = false;
  bool get _selectionMode => _selectedNoteIds.isNotEmpty;
  List<Note> get _selectedNotes => filtered.where((note) => _selectedNoteIds.contains(note.id)).toList();
  final textColorPalette=<int>[];
  bool showPinnedOnly=false;
  bool fullCardPreview = false;
  double noteCardBackgroundOpacity = 100.0;
  double noteCardBackgroundBlur = 0.0;
  String pageDisplayMode = 'scroll';
  bool showSmartQuoteCard = true;
  bool previousTitlePickerEnabled = true;
  bool _smartQuoteCardHidden = false;
  Timer? _smartQuoteHoldTimer;
  Offset? _smartQuoteHoldOrigin;
  bool _smartQuoteLongPressTriggered = false;
  bool isSearchExpanded=false;
  bool _showFolderList = false;
  final noteBackgroundColors=<String, int>{};
  bool globalThemeApplied = false;
  NoteTheme? globalNoteTheme;
  static const defaultThemes=[NoteTheme('یاسی',0xFFEDE7F6),NoteTheme('آبی',0xFFE3F2FD),NoteTheme('سبز',0xFFE8F5E9),NoteTheme('صورتی',0xFFFCE4EC),NoteTheme('هلویی',0xFFFFEAD5)];

  @override
  void initState(){super.initState();WidgetsBinding.instance.addObserver(this);search.addListener(()=>setState((){}));noteAudioPlayer.onPlayerComplete.listen((_){if(mounted)setState(()=>currentlyPlayingAudio=null);});load();}

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !loading) {
      // A native Android screen (such as Quick Note) may have changed the
      // SharedPreferences file while this Flutter page stayed in memory.
      // Reload the notebook instead of only rebuilding the old in-memory list.
      _reloadNotesFromStorage();
    }
  }

  Future<void> _reloadNotesFromStorage() async {
    try {
      final latestNotes = await repository.loadNotes();
      if (!mounted) return;
      setState(() {
        notes
          ..clear()
          ..addAll(latestNotes);
        _assignRandomFeaturedQuote(latestNotes, excludeTitle: featuredNote?.title.trim());
        if (!globalThemeApplied) _randomizeNoteBackgrounds();
      });
    } catch (error, stackTrace) {
      debugPrint('Notebook refresh failed: $error\\n$stackTrace');
    }
  }

  void _randomizeNoteBackgrounds() {
    final availableThemes = themes.where((theme) => randomThemeNames.contains(theme.name)).toList();
    final themePool = availableThemes.isNotEmpty
        ? availableThemes
        : (themes.isEmpty ? defaultThemes : themes);
    if (themePool.isEmpty) return;
    final random = Random();
    noteBackgroundColors
      ..clear()
      ..addEntries(notes.map((note) => MapEntry(
        note.id,
        themePool[random.nextInt(themePool.length)].backgroundColor,
      )));
  }

  int _backgroundColorFor(Note note) {
    if (globalThemeApplied) return note.themeColor;
    final availableThemes = themes.where((theme) => randomThemeNames.contains(theme.name)).toList();
    final themePool = availableThemes.isNotEmpty
        ? availableThemes
        : (themes.isEmpty ? defaultThemes : themes);
    if (themePool.isEmpty) return note.themeColor;
    return noteBackgroundColors.putIfAbsent(
      note.id,
      () => themePool[Random().nextInt(themePool.length)].backgroundColor,
    );
  }

  Future<void> _setFullCardPreview(bool value) async {
    if (fullCardPreview == value) return;
    setState(() => fullCardPreview = value);
    try {
      await repository.saveFullCardPreview(value);
    } catch (error) {
      if (!mounted) return;
      setState(() => fullCardPreview = !value);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('ذخیره تنظیم نمایش کارت ناموفق بود: $error')),
      );
    }
  }

  void _startSmartQuoteHold(PointerDownEvent event) {
    _smartQuoteHoldTimer?.cancel();
    _smartQuoteHoldOrigin = event.position;
    _smartQuoteLongPressTriggered = false;
    _smartQuoteHoldTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      _smartQuoteLongPressTriggered = true;
      setState(() => _smartQuoteCardHidden = !_smartQuoteCardHidden);
    });
  }

  void _moveSmartQuoteHold(PointerMoveEvent event) {
    final origin = _smartQuoteHoldOrigin;
    if (origin != null && (event.position - origin).distance > 12) {
      _smartQuoteHoldTimer?.cancel();
      _smartQuoteHoldTimer = null;
    }
  }

  void _endSmartQuoteHold({bool cancelled = false}) {
    _smartQuoteHoldTimer?.cancel();
    _smartQuoteHoldTimer = null;
    _smartQuoteHoldOrigin = null;
    if (cancelled) _smartQuoteLongPressTriggered = false;
  }

  void _handleRandomButtonTap() {
    if (_smartQuoteLongPressTriggered) {
      _smartQuoteLongPressTriggered = false;
      return;
    }
    _refreshFeaturedNote();
  }

  void _refreshFeaturedNote() {
    if (!mounted || loading) return;
    setState(() => _assignRandomFeaturedQuote(
      notes,
      excludeTitle: featuredNote?.title.trim(),
    ));
  }

  _SmartQuoteCandidate? _chooseFeaturedQuote(List<Note> source, {String? excludeTitle}) {
    final byTitle = <String, List<_SmartQuoteCandidate>>{};
    for (final note in source) {
      final titleKey = note.title.trim();
      final segments = _smartQuoteSegments(note.body);
      if (segments.isEmpty) continue;
      final candidates = byTitle.putIfAbsent(titleKey, () => <_SmartQuoteCandidate>[]);
      for (final segment in segments) {
        candidates.add(_SmartQuoteCandidate(note, segment));
      }
    }
    if (byTitle.isEmpty) return null;
    var titles = byTitle.keys.toList();
    if (excludeTitle != null && titles.length > 1) {
      final alternatives = titles.where((title) => title != excludeTitle).toList();
      if (alternatives.isNotEmpty) titles = alternatives;
    }
    final random = Random();
    final selectedTitle = titles[random.nextInt(titles.length)];
    final candidates = byTitle[selectedTitle]!;
    return candidates[random.nextInt(candidates.length)];
  }

  void _assignRandomFeaturedQuote(List<Note> source, {String? excludeTitle}) {
    final selected = _chooseFeaturedQuote(source, excludeTitle: excludeTitle);
    featuredNote = selected?.note;
    featuredText = selected?.text ?? '';
  }
  Future<void> load() async {
    try {
      final loadedNotes = await repository.loadNotes();
      final loadedThemes = await repository.loadThemes();
      final loadedFolders = await repository.loadFolders();
      final loadedTrashEntries = await repository.loadTrashEntries();
      final loadedFonts = await repository.loadCustomFonts();
      final loadedRandomThemeNames = await repository.loadRandomThemeNames();
      final loadedPinnedNoteIds = await repository.loadPinnedNoteIds();
      final loadedPinnedFolderIds = await repository.loadPinnedFolderIds();
      final loadedTextColorPalette = await repository.loadTextColorPalette();
      final loadedAppFontFamily = await repository.loadAppInterfaceFontFamily();
      final loadedAppTheme = await repository.loadAppTheme();
      final loadedBackgroundImagePath = await repository.loadAppBackgroundImagePath();
      final loadedBackgroundImageOpacity = await repository.loadAppBackgroundImageOpacity();
      final loadedNoteCardBackgroundOpacity = await repository.loadEditorBackgroundOpacity();
      final loadedNoteCardBackgroundBlur = await repository.loadEditorBackgroundBlur();
      final loadedFullCardPreview = await repository.loadFullCardPreview();
      final loadedPageDisplayMode = await repository.loadPageDisplayMode();
      final loadedSmartQuoteCardEnabled = await repository.loadSmartQuoteCardEnabled();
      final loadedPreviousTitlePickerEnabled = await repository.loadPreviousTitlePickerEnabled();
      final loadedGlobalThemeApplied = await repository.loadGlobalThemeApplied();
      final loadedGlobalNoteTheme = await repository.loadGlobalNoteTheme();
      notes.addAll(loadedNotes);
      _assignRandomFeaturedQuote(loadedNotes);
      themes.addAll(loadedThemes);
      folders.addAll(loadedFolders);
      trashEntries.addAll(loadedTrashEntries);
      customFonts.addAll(loadedFonts);
      randomThemeNames.addAll(loadedRandomThemeNames);
      pinnedNoteIds.addAll(loadedPinnedNoteIds);
      pinnedFolderIds.addAll(loadedPinnedFolderIds);
      fullCardPreview = loadedFullCardPreview;
      noteCardBackgroundOpacity = loadedNoteCardBackgroundOpacity.clamp(0.0, 100.0).toDouble();
      noteCardBackgroundBlur = loadedNoteCardBackgroundBlur.clamp(0.0, 100.0).toDouble();
      pageDisplayMode = loadedPageDisplayMode;
      showSmartQuoteCard = loadedSmartQuoteCardEnabled;
      previousTitlePickerEnabled = loadedPreviousTitlePickerEnabled;
      globalThemeApplied = loadedGlobalThemeApplied;
      globalNoteTheme = loadedGlobalNoteTheme;
      textColorPalette.addAll(loadedTextColorPalette);
      for (final entry in customFonts.entries) {
        try {
          final file = File(entry.value);
          if (await file.exists()) {
            final bytes = await file.readAsBytes();
            final loader = FontLoader(entry.key)..addFont(Future.value(ByteData.sublistView(bytes)));
            await loader.load();
          }
        } catch (_) { /* An unavailable custom font must not block opening the notebook. */ }
      }
      appInterfaceFontFamily.value = customFonts.containsKey(loadedAppFontFamily)
          ? loadedAppFontFamily
          : 'Estedad';
      appThemeName.value = ['سفید', 'سیاه', 'دودی', 'نقره‌ای'].contains(loadedAppTheme) ? loadedAppTheme : 'دودی';
      appBackgroundImagePath.value = loadedBackgroundImagePath;
      appBackgroundOpacity.value = loadedBackgroundImageOpacity.clamp(0.0, 100.0) / 100.0;
      if (themes.isEmpty) themes.addAll(defaultThemes);
      if (randomThemeNames.isEmpty) randomThemeNames.addAll(themes.map((theme) => theme.name));
      if (!globalThemeApplied) _randomizeNoteBackgrounds();
      if (mounted) setState(() => loading = false);
      await persistThemes();
      await _openPendingSmartQuoteNote();
    } catch (error, stackTrace) {
      debugPrint('Notebook load failed: $error\\n$stackTrace');
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _openPendingSmartQuoteNote() async {
    final noteId = await HomeWidgetSync.consumePendingSmartQuoteNoteId();
    if (!mounted || noteId == null || noteId.isEmpty) return;
    Note? target;
    for (final note in notes) {
      if (note.id == noteId) {
        target = note;
        break;
      }
    }
    if (target != null) {
      final selectedNote = target;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) edit(note: selectedNote);
      });
    }
  }

  Future<void> persist() => repository.saveNotes(notes);
  Future<void> persistFolders() => repository.saveFolders(folders);
  Future<void> persistTrash() => repository.saveTrashEntries(trashEntries);
  Future<void> persistThemes() => repository.saveThemes(themes);
  Future<void> persistPinnedNotes() => repository.savePinnedNoteIds(pinnedNoteIds.toList());
  Future<void> persistPinnedFolders() => repository.savePinnedFolderIds(pinnedFolderIds.toList());

  Future<void> togglePinnedNote(Note note) async {
    setState(() {
      if (!pinnedNoteIds.add(note.id)) pinnedNoteIds.remove(note.id);
    });
    await persistPinnedNotes();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(pinnedNoteIds.contains(note.id) ? 'یادداشت سنجاق شد' : 'سنجاق یادداشت برداشته شد'),
      ));
    }
  }

  Future<void> togglePinnedFolder(NoteFolder folder) async {
    setState(() {
      if (!pinnedFolderIds.add(folder.id)) pinnedFolderIds.remove(folder.id);
    });
    await persistPinnedFolders();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(pinnedFolderIds.contains(folder.id) ? 'پوشه سنجاق شد' : 'سنجاق پوشه برداشته شد'),
      ));
    }
  }

  Future<void> createFolder() async {
    final controller=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(c)=>Directionality(textDirection:TextDirection.rtl,child:AlertDialog(
      title:const Text('ایجاد پوشه'),content:TextField(controller:controller,autofocus:true,maxLength:30,decoration:const InputDecoration(labelText:'نام پوشه',hintText:'مثلاً کار و پروژه‌ها')),
      actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('انصراف')),FilledButton(onPressed:()=>Navigator.pop(c,controller.text.trim()),child:const Text('ایجاد'))])));
    controller.dispose();
    if(name==null||name.trim().isEmpty)return;
    final nameKey = _duplicateKey(name);
    if (folders.any((folder) => _duplicateKey(folder.name) == nameKey)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('این موضوع از قبل وجود دارد؛ نام دیگری انتخاب کن.')),
      );
      return;
    }
    final folder=NoteFolder(DateTime.now().microsecondsSinceEpoch.toString(),name.trim());
    setState((){folders.add(folder);selectedFolderId=folder.id;showUnfiledOnly=false;showAllNotes=false;showPinnedOnly=false;});
    await persistFolders();
  }
  Future<Note?> moveNote(Note note) async {
    final folderScrollController = ScrollController();
    final destination = await showDialog<String?>(
      context: context,
      builder: (dialogContext) {
        final availableListHeight = MediaQuery.sizeOf(dialogContext).height * 0.55;
        final listHeight = (folders.length * 56.0)
            .clamp(0.0, availableListHeight)
            .toDouble();

        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('انتقال یادداشت به پوشه'),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.inbox_outlined),
                    title: const Text('بدون پوشه'),
                    onTap: () => Navigator.pop(dialogContext, ''),
                  ),
                  if (folders.isNotEmpty)
                    SizedBox(
                      height: listHeight,
                      child: Scrollbar(
                        controller: folderScrollController,
                        thumbVisibility: true,
                        interactive: true,
                        child: ListView.builder(
                          controller: folderScrollController,
                          primary: false,
                          itemCount: folders.length,
                          itemBuilder: (context, index) {
                            final folder = folders[index];
                            return ListTile(
                              leading: const Icon(Icons.folder_outlined),
                              title: Text(
                                folder.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () => Navigator.pop(dialogContext, folder.id),
                            );
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('انصراف'),
              ),
            ],
          ),
        );
      },
    );
    folderScrollController.dispose();

    if (!mounted || destination == null) return null;
    final id = destination.isEmpty ? null : destination;
    Note? movedNote;
    setState(() {
      final i = notes.indexWhere((n) => n.id == note.id);
      if (i >= 0) {
        final n = notes[i];
        movedNote = Note(
          n.id, n.title, n.body, DateTime.now(), List.of(n.images),
          n.themeColor, n.themeTextColor, n.themeFontFamily, id,
          List.of(n.audios), n.backgroundImagePath,
        );
        notes[i] = movedNote!;
        if (featuredNote?.id == n.id) featuredNote = movedNote;
      }
    });
    if (movedNote == null) return null;
    await persist();
    if (mounted) {
      final destinationName = id == null
          ? 'بدون پوشه'
          : folders.where((folder) => folder.id == id).map((folder) => folder.name).firstOrNull ?? 'پوشه انتخاب‌شده';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('یادداشت به «$destinationName» منتقل شد.')),
      );
    }
    return movedNote;
  }
  Future<void> manageFolders() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => FolderManagerDialog(
        initialFolders: List<NoteFolder>.of(folders),
        onSave: (updatedFolders, deletedIds) async {
          final deletedEntries = <TrashEntry>[];
          for (final folderId in deletedIds) {
            final folder = folders.where((item) => item.id == folderId).firstOrNull;
            if (folder == null) continue;
            final folderNotes = notes.where((note) => note.folderId == folderId).toList();
            deletedEntries.add(TrashEntry(
              id: 'folder-${folder.id}-${DateTime.now().microsecondsSinceEpoch}',
              deletedAt: DateTime.now(),
              folder: folder,
              folderNotes: folderNotes,
              folderWasPinned: pinnedFolderIds.contains(folder.id),
              pinnedNoteIds: folderNotes
                  .where((note) => pinnedNoteIds.contains(note.id))
                  .map((note) => note.id)
                  .toList(),
            ));
          }
          if (deletedEntries.isNotEmpty) {
            trashEntries.addAll(deletedEntries);
            await persistTrash();
          }
          setState(() {
            folders..clear()..addAll(updatedFolders);
            for (final folderId in deletedIds) {
              final deletedNoteIds = notes
                  .where((note) => note.folderId == folderId)
                  .map((note) => note.id)
                  .toSet();
              notes.removeWhere((note) => note.folderId == folderId);
              pinnedNoteIds.removeAll(deletedNoteIds);
              pinnedFolderIds.remove(folderId);
              if (selectedFolderId == folderId) {
                selectedFolderId = null;
                showUnfiledOnly = true;
                showAllNotes = false;
              }
            }
            if (featuredNote != null && !notes.any((note) => note.id == featuredNote!.id)) {
              _assignRandomFeaturedQuote(notes);
            }
          });
          await persistFolders();
          await persist();
          await persistPinnedFolders();
          await persistPinnedNotes();
        },
        onSelect: (folder) {
          setState(() { selectedFolderId = folder.id; showUnfiledOnly = false; showAllNotes = false; showPinnedOnly = false; _showFolderList = false; });
        },
        initialPinnedFolderIds: Set<String>.of(pinnedFolderIds),
        onTogglePin: togglePinnedFolder,
      ),
    );
  }

  Future<void> managePageDisplaySettings() async {
    final selectedMode = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => PageDisplaySettingsPage(initialMode: pageDisplayMode),
      ),
    );
    if (selectedMode == null || !mounted || selectedMode == pageDisplayMode) return;
    try {
      await repository.savePageDisplayMode(selectedMode);
      if (mounted) setState(() => pageDisplayMode = selectedMode);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تنظیمات صفحه ذخیره شد.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ذخیره تنظیمات صفحه ناموفق بود: $error')),
        );
      }
    }
  }

  Future<void> _openStructureManager() async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => StructureManagerPage(
        folders: folders,
        notes: notes,
        pinnedNoteIds: Set<String>.of(pinnedNoteIds),
        onCreateFolder: createFolder,
        onCreateTopic: (folderId) => edit(folderId: folderId),
        onEditTopic: (note) => edit(note: note),
        onDeleteTopic: remove,
        onRenameFolder: _renameFolderFromStructure,
        onDeleteFolder: _deleteFolderFromStructure,
        onMoveTopics: _moveTopicsFromStructure,
        onDeleteTopics: _deleteTopicsFromStructure,
        onOpenFolder: (folder) {
          Navigator.of(context).pop();
          setState(() {
            selectedFolderId = folder.id;
            showUnfiledOnly = false;
            showAllNotes = false;
            showPinnedOnly = false;
            _showFolderList = false;
          });
        },
        onOpenAll: () {
          Navigator.of(context).pop();
          setState(() {
            selectedFolderId = null;
            showUnfiledOnly = false;
            showAllNotes = true;
            showPinnedOnly = false;
            _showFolderList = false;
          });
        },
        onOpenNoTopic: () {
          Navigator.of(context).pop();
          setState(() {
            selectedFolderId = null;
            showUnfiledOnly = true;
            showAllNotes = false;
            showPinnedOnly = false;
            _showFolderList = false;
          });
        },
      ),
    ));
  }

  Future<void> _moveTopicsFromStructure(List<Note> selected, String? targetFolderId) async {
    if (selected.isEmpty) return;
    final ids = selected.map((note) => note.id).toSet();
    setState(() {
      for (var i = 0; i < notes.length; i++) {
        final note = notes[i];
        if (!ids.contains(note.id)) continue;
        notes[i] = Note(
          note.id, note.title, note.body, DateTime.now(), List.of(note.images),
          note.themeColor, note.themeTextColor, note.themeFontFamily,
          targetFolderId, List.of(note.audios), note.backgroundImagePath,
        );
      }
    });
    await persist();
  }

  Future<void> _deleteTopicsFromStructure(List<Note> selected) async {
    if (selected.isEmpty) return;
    for (final note in selected) {
      trashEntries.add(TrashEntry(
        id: 'note-${note.id}-${DateTime.now().microsecondsSinceEpoch}',
        deletedAt: DateTime.now(),
        note: note,
        pinnedNoteIds: pinnedNoteIds.contains(note.id) ? [note.id] : const [],
      ));
    }
    await persistTrash();
    final ids = selected.map((note) => note.id).toSet();
    setState(() {
      notes.removeWhere((note) => ids.contains(note.id));
      pinnedNoteIds.removeAll(ids);
      if (featuredNote != null && ids.contains(featuredNote!.id)) {
        _assignRandomFeaturedQuote(notes);
      }
    });
    await persist();
    await persistPinnedNotes();
  }

  Future<void> _renameFolderFromStructure(NoteFolder folder) async {
    final controller = TextEditingController(text: folder.name);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تغییر نام پوشه'),
          content: TextField(controller: controller, autofocus: true, maxLength: 30),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('ذخیره')),
          ],
        ),
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    final nameKey = _duplicateKey(name);
    if (folders.any((item) => item.id != folder.id && _duplicateKey(item.name) == nameKey)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('موضوعی با این نام از قبل وجود دارد؛ تغییر نام انجام نشد.')),
      );
      return;
    }
    final index = folders.indexWhere((item) => item.id == folder.id);
    if (index < 0) return;
    setState(() => folders[index] = NoteFolder(folder.id, name));
    await persistFolders();
  }

  Future<void> _deleteFolderFromStructure(NoteFolder folder) async {
    final dependentNotes = notes.where((note) => note.folderId == folder.id).length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('انتقال پوشه به سطل زباله'),
          content: Text(
            'پوشه «${folder.name}» به همراه $dependentNotes یادداشت و تصاویرشان به سطل زباله منتقل می‌شود و قابل بازیابی خواهد بود.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('ادامه')),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _moveFolderToTrash(folder);
  }

  Future<void> _openWidgetSettings() async {
    final selectedNoteIds = await repository.loadWidgetSelectedNoteIds();
    final selectedFolderIds = await repository.loadWidgetSelectedFolderIds();
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => WidgetSettingsPage(
          notes: List<Note>.of(notes),
          folders: List<NoteFolder>.of(folders),
          initialSelectedNoteIds: selectedNoteIds,
          initialSelectedFolderIds: selectedFolderIds,
          onSave: (noteIds, folderIds) async {
            await repository.saveWidgetContentSelection(
              noteIds: noteIds,
              folderIds: folderIds,
            );
          },
        ),
      ),
    );
  }

  Future<void> _openSettingsMenu() async {
    String? selectedAction;
    bool? nextThemeMode;
    bool? nextCardMode;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تنظیمات'),
            contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            content: SizedBox(
              width: 310,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile.adaptive(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    title: const Text('تم تصادفی / تم انتخابی'),
                    subtitle: Text((nextThemeMode ?? globalThemeApplied) ? 'تم انتخابی' : 'تم تصادفی'),
                    value: nextThemeMode ?? globalThemeApplied,
                    onChanged: (value) {
                      updateDialog(() => nextThemeMode = value);
                    },
                  ),
                  SwitchListTile.adaptive(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    title: const Text('نمایش کامل کارت / نمایش خلاصه کارت'),
                    subtitle: Text((nextCardMode ?? fullCardPreview) ? 'نمایش کامل کارت' : 'نمایش خلاصه کارت'),
                    value: nextCardMode ?? fullCardPreview,
                    onChanged: (value) {
                      updateDialog(() => nextCardMode = value);
                    },
                  ),
                  const Divider(height: 8),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.palette_outlined),
                    title: const Text('مدیریت تم'),
                    onTap: () {
                      selectedAction = 'themes';
                      Navigator.pop(dialogContext);
                    },
                  ),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.import_export_rounded),
                    title: const Text('مدیریت ورود و خروج'),
                    onTap: () {
                      selectedAction = 'import_export';
                      Navigator.pop(dialogContext);
                    },
                  ),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.widgets_outlined),
                    title: const Text('تنظیمات ویجت'),
                    onTap: () {
                      selectedAction = 'widget_settings';
                      Navigator.pop(dialogContext);
                    },
                  ),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.delete_outline),
                    title: Text('سطل زباله (${trashEntries.length})'),
                    onTap: () {
                      selectedAction = 'trash';
                      Navigator.pop(dialogContext);
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('بستن'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (nextThemeMode != null && nextThemeMode != globalThemeApplied) {
      await _applyThemeToAllNotes(randomize: nextThemeMode == false);
    }
    if (!mounted) return;
    if (nextCardMode != null && nextCardMode != fullCardPreview) {
      await _setFullCardPreview(nextCardMode == true);
    }
    if (!mounted) return;
    if (selectedAction == 'themes') {
      await manageThemes();
    } else if (selectedAction == 'import_export') {
      await _openImportExportMenu();
    } else if (selectedAction == 'trash') {
      await _openTrash();
    } else if (selectedAction == 'widget_settings') {
      await _openWidgetSettings();
    }
  }

  Future<void> _openImportExportMenu() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text('مدیریت ورود و خروج', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
              ListTile(
                leading: const Icon(Icons.backup_outlined),
                title: const Text('خروجی فایل پشتیبان'),
                onTap: () => Navigator.pop(sheetContext, 'backup_export'),
              ),
              ListTile(
                leading: const Icon(Icons.settings_backup_restore),
                title: const Text('ورود فایل پشتیبان'),
                onTap: () => Navigator.pop(sheetContext, 'backup_import'),
              ),
              ListTile(
                leading: const Icon(Icons.file_download_outlined),
                title: const Text('خروجی Word'),
                onTap: () => Navigator.pop(sheetContext, 'word_export'),
              ),
              ListTile(
                leading: const Icon(Icons.file_open_outlined),
                title: const Text('ورود Word'),
                onTap: () => Navigator.pop(sheetContext, 'word_import'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'backup_export':
        await createBackup();
        break;
      case 'backup_import':
        await restoreBackup();
        break;
      case 'word_export':
        await exportDocx(notes);
        break;
      case 'word_import':
        await importDocx();
        break;
    }
  }

  Future<void> manageThemes() async {
    final result=await Navigator.of(context).push<ThemeManagerResult>(
      MaterialPageRoute(
        builder:(context)=>ThemeManagerPage(
          initialThemes:List.of(themes),
          customFonts:customFonts.keys.toList(),
          initialRandomThemeNames:randomThemeNames.toList(),
          initialTextColorPalette:List<int>.of(textColorPalette),
          initialAppFontFamily:appInterfaceFontFamily.value,
          initialAppThemeName:appThemeName.value,
          initialShowSmartQuoteCard:showSmartQuoteCard,
          initialPreviousTitlePickerEnabled:previousTitlePickerEnabled,
          initialBackgroundImagePath: appBackgroundImagePath.value,
          initialBackgroundImageOpacity: appBackgroundOpacity.value * 100,
          onAddCustomFont:() async {
            await addCustomFont();
            return customFonts.keys.toList();
          },
        ),
      ),
    );
    if(result!=null){
      setState((){
        themes..clear()..addAll(result.themes);
        randomThemeNames..clear()..addAll(result.randomThemeNames);
        textColorPalette..clear()..addAll(result.textColorPalette);        appInterfaceFontFamily.value = result.appFontFamily;
        appThemeName.value = result.appThemeName;
        appBackgroundImagePath.value = result.backgroundImagePath;
        appBackgroundOpacity.value = result.backgroundImageOpacity.clamp(0.0, 100.0) / 100.0;
        showSmartQuoteCard = result.showSmartQuoteCard;
        previousTitlePickerEnabled = result.previousTitlePickerEnabled;
      });
      await persistThemes();
      await repository.saveRandomThemeNames(randomThemeNames.toList());
      await repository.saveTextColorPalette(textColorPalette);
      await repository.saveAppInterfaceFontFamily(result.appFontFamily);
      await repository.saveAppTheme(result.appThemeName);
      await repository.saveAppBackgroundImagePath(result.backgroundImagePath);
      await repository.saveAppBackgroundImageOpacity(result.backgroundImageOpacity);
      await repository.saveSmartQuoteCardEnabled(result.showSmartQuoteCard);
      await repository.savePreviousTitlePickerEnabled(result.previousTitlePickerEnabled);
      await HomeWidgetSync.refresh();
    }
  }
  Future<void> addCustomFont() async {
    final picked=await FilePicker.pickFiles(type:FileType.custom,allowedExtensions:['ttf','otf']);
    if(picked.isEmpty)return;
    var added = 0;
    final failures = <String>[];
    for (final file in picked) {
    final filePath = file.path;
    if (filePath == null || filePath.isEmpty) {
      failures.add(file.name);
      continue;
    }
    try {
      final bytes = await File(filePath).readAsBytes();
    final parts=file.name.split('.');
    final original=parts.length>1?parts.sublist(0,parts.length-1).join('.'):file.name;
    final family = 'custom_${original.replaceAll(RegExp(r'[^A-Za-z0-9_]+'), '_')}_${DateTime.now().microsecondsSinceEpoch}';
    final dir=await getApplicationDocumentsDirectory();
    final folder = Directory('${dir.path}/custom_fonts');
    if(!await folder.exists())await folder.create(recursive:true);
    final ext=(file.extension??'ttf').toLowerCase();
    final saved = File('${folder.path}/$family.$ext');
    await saved.writeAsBytes(bytes,flush:true);
    try {
      final loader=FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    } catch(e) {
      failures.add(file.name);
      continue;
    }
    customFonts[family]=saved.path;
    added++;
    } catch (error) { failures.add(file.name); }
    }
    if (added > 0) await repository.saveCustomFonts(customFonts);
    if(mounted){
      setState((){});
      final message = failures.isEmpty ? '$added فونت با موفقیت اضافه شد.' : '$added فونت اضافه شد؛ ${failures.length} فایل ناموفق بود.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message)));
    }
  }
  List<Note> get filtered {
    final q=search.text.trim().toLowerCase();
    final list=notes.where((n) =>
      (!showPinnedOnly || pinnedNoteIds.contains(n.id)) &&
      // A non-empty search is global: do not restrict matches to the
      // currently selected folder or the unfiled-notes view.
      (q.isNotEmpty ||
          (showPinnedOnly
              ? true
              : showAllNotes
                  ? true
                  : showUnfiledOnly
                      ? (!pinnedNoteIds.contains(n.id) &&
                          (n.folderId == null || n.title.trim().isEmpty))
                      : selectedFolderId != null && n.folderId == selectedFolderId)) &&
      (n.title.toLowerCase().contains(q) || _notePlainText(n.body).toLowerCase().contains(q))
    ).toList();
    list.sort((a,b){
      final pinOrder=(pinnedNoteIds.contains(b.id)?1:0).compareTo(pinnedNoteIds.contains(a.id)?1:0);
      return pinOrder!=0?pinOrder:b.updated.compareTo(a.updated);
    });
    return list;
  }
  List<String> _matchingLines(Note note, String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return const [];
    return _notePlainText(note.body).split(RegExp(r'\r?\n'))
        .where((line) => line.toLowerCase().contains(normalized))
        .map((line) => line.trim()).where((line) => line.isNotEmpty).toList();
  }
  Widget _searchHighlightedText(String text, String query, {required Color textColor, required String? fontFamily}) {
    final needle = query.trim();
    if (needle.isEmpty) return Text(text, style: TextStyle(fontSize: 16, height: 1.45, color: textColor, fontFamily: fontFamily));
    final lowerText = text.toLowerCase();
    final lowerNeedle = needle.toLowerCase();
    final spans = <TextSpan>[];
    var cursor = 0;
    while (cursor < text.length) {
      final found = lowerText.indexOf(lowerNeedle, cursor);
      if (found < 0) { spans.add(TextSpan(text: text.substring(cursor))); break; }
      if (found > cursor) spans.add(TextSpan(text: text.substring(cursor, found)));
      final end = found + needle.length;
      spans.add(TextSpan(text: text.substring(found, end), style: const TextStyle(color: Color(0xFF7A3E00), backgroundColor: Color(0xFFFFD54F), fontWeight: FontWeight.w900)));
      cursor = end;
    }
    return RichText(text: TextSpan(style: TextStyle(fontSize: 16, height: 1.45, color: textColor, fontFamily: fontFamily, fontWeight: FontWeight.w600), children: spans));
  }

  NoteTheme _defaultThemeForNewNote() {
    if (globalThemeApplied) {
      if (globalNoteTheme != null) return globalNoteTheme!;
      if (notes.isNotEmpty) {
        final firstNote = notes.first;
        return NoteTheme(
          'تم سراسری',
          firstNote.themeColor,
          firstNote.themeTextColor,
          firstNote.themeFontFamily,
        );
      }
    }

    final availableThemes = themes
        .where((theme) => randomThemeNames.contains(theme.name))
        .toList();
    final themePool = availableThemes.isEmpty
        ? (themes.isEmpty ? defaultThemes : themes)
        : availableThemes;
    return themePool[Random().nextInt(themePool.length)];
  }

  Future<void> edit({Note? note, String? searchQuery, String? folderId}) async {
    final widgetCustomTitles = await repository.loadQuickNoteCustomTitles();
    if (!mounted) return;
    final selected = note == null
        ? _defaultThemeForNewNote()
        : NoteTheme('فعلی', note.themeColor, note.themeTextColor, note.themeFontFamily);
    final initialTheme = selected;
    final result=await Navigator.push<Note>(context,MaterialPageRoute(builder:(_)=>EditorPage(note:note,searchQuery:searchQuery,themes:themes,customFonts:customFonts.keys.toList(),previousTitles:notes.map((item)=>item.title.trim()).where((value)=>value.isNotEmpty).toSet().toList(),existingNotes:List<Note>.of(notes),initialTheme:initialTheme,initialFolderId:note?.folderId??folderId??selectedFolderId,backgroundColorOverride:note == null ? null : _backgroundColorFor(note),pageDisplayMode:pageDisplayMode,previousTitlePickerEnabled:previousTitlePickerEnabled,widgetCustomTitles:widgetCustomTitles,onBackgroundOpacityChanged:(value){if(mounted)setState(()=>noteCardBackgroundOpacity=value);},onAutoSave:(draft) async { if(!mounted)return; setState(() { final i=notes.indexWhere((n)=>n.id==draft.id); if(i<0){notes.add(draft);}else{notes[i]=draft;} }); await persist(); },onAppendComplete:(sourceNoteId,targetNoteId) async { if(!mounted || sourceNoteId==targetNoteId)return; setState(() { notes.removeWhere((n)=>n.id==sourceNoteId); pinnedNoteIds.remove(sourceNoteId); if(featuredNote?.id==sourceNoteId)featuredNote=null; }); await persist(); await persistPinnedNotes(); _refreshFeaturedNote(); },onMoveNote:moveNote,onDeleteNote:removeWithResult,onShowNoteMenu:(draft,onSave,onEdit,onMove,onDelete,onTheme,anchorContext)=>showNoteMenu(draft,onSave:onSave,onEdit:onEdit,onMove:onMove,onDelete:onDelete,onTheme:onTheme,anchorContext:anchorContext))));
    if(result==null){_refreshFeaturedNote();return;}
    setState(() { final i=notes.indexWhere((n)=>n.id==result.id); if(i<0){notes.add(result);}else{notes[i]=result;} if(featuredNote?.id==result.id)featuredNote=result; });
    await persist();
    _refreshFeaturedNote();
  }
  void _startNoteHold(Note note) {
    _noteHoldTimer?.cancel();
    _noteHoldTriggered = false;
    // Avoid interpreting a slightly slow ordinary tap as a long press.
    _noteHoldTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted || _selectionMode) return;
      _noteHoldTriggered = true;
      setState(() => _revealedNoteMenuId = note.id);
    });
  }

  void _cancelNoteHold() {
    _noteHoldTimer?.cancel();
    _noteHoldTimer = null;
  }

  void _toggleNoteSelection(Note note) {
    setState(() {
      if (!_selectedNoteIds.add(note.id)) _selectedNoteIds.remove(note.id);
    });
  }

  void _selectAllVisibleNotes() {
    final ids = filtered.map((note) => note.id).toSet();
    setState(() {
      if (ids.isNotEmpty && _selectedNoteIds.containsAll(ids)) {
        _selectedNoteIds.removeAll(ids);
      } else {
        _selectedNoteIds.addAll(ids);
      }
    });
  }

  void _clearSelection() => setState(_selectedNoteIds.clear);

  Future<void> _deleteSelectedNotes() async {
    final selected = List<Note>.of(_selectedNotes);
    if (selected.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('انتقال گروهی به سطل زباله'),
        content: Text('${selected.length} یادداشت به همراه تصاویرشان به سطل زباله منتقل شوند؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('انتقال')),
        ],
      ),
    );
    if (confirmed != true) return;
    for (final note in selected) {
      trashEntries.add(TrashEntry(
        id: 'note-${note.id}-${DateTime.now().microsecondsSinceEpoch}',
        deletedAt: DateTime.now(),
        note: note,
        pinnedNoteIds: pinnedNoteIds.contains(note.id) ? [note.id] : const [],
      ));
    }
    await persistTrash();
    final ids = selected.map((note) => note.id).toSet();
    setState(() {
      notes.removeWhere((note) => ids.contains(note.id));
      pinnedNoteIds.removeAll(ids);
      _selectedNoteIds.clear();
      if (featuredNote != null && ids.contains(featuredNote!.id)) {
        _assignRandomFeaturedQuote(notes);
      }
    });
    await persist();
    await persistPinnedNotes();
  }

  Future<void> _moveSelectedNotes() async {
    final selected = _selectedNotes;
    if (selected.isEmpty) return;
    final controller = ScrollController();
    final destination = await showDialog<String?>(
      context: context,
      builder: (dialogContext) {
        final height = (folders.length * 56.0)
            .clamp(0.0, MediaQuery.sizeOf(dialogContext).height * .55)
            .toDouble();
        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text('انتقال ${selected.length} یادداشت به پوشه'),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(
                  leading: const Icon(Icons.inbox_outlined),
                  title: const Text('بدون پوشه'),
                  onTap: () => Navigator.pop(dialogContext, ''),
                ),
                if (folders.isNotEmpty)
                  SizedBox(
                    height: height,
                    child: Scrollbar(
                      controller: controller,
                      thumbVisibility: true,
                      interactive: true,
                      child: ListView.builder(
                        controller: controller,
                        primary: false,
                        itemCount: folders.length,
                        itemBuilder: (context, index) {
                          final folder = folders[index];
                          return ListTile(
                            leading: const Icon(Icons.folder_outlined),
                            title: Text(folder.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                            onTap: () => Navigator.pop(dialogContext, folder.id),
                          );
                        },
                      ),
                    ),
                  ),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('انصراف')),
            ],
          ),
        );
      },
    );
    controller.dispose();
    if (destination == null) return;
    final targetFolderId = destination.isEmpty ? null : destination;
    final ids = selected.map((note) => note.id).toSet();
    setState(() {
      for (var i = 0; i < notes.length; i++) {
        final note = notes[i];
        if (!ids.contains(note.id)) continue;
        notes[i] = Note(
          note.id, note.title, note.body, DateTime.now(), List.of(note.images),
          note.themeColor, note.themeTextColor, note.themeFontFamily,
          targetFolderId, List.of(note.audios), note.backgroundImagePath,
        );
      }
      _selectedNoteIds.clear();
    });
    await persist();
  }

  Future<void> _applyThemeToAllNotes({required bool randomize}) async {
    if (notes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('هنوز یادداشتی برای تغییر تم وجود ندارد.')),
      );
      return;
    }
    if (themes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('هنوز تمی برای انتخاب وجود ندارد.')),
      );
      return;
    }

    NoteTheme? selectedTheme;
    if (!randomize) {
      selectedTheme = await showDialog<NoteTheme>(
        context: context,
        builder: (dialogContext) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('انتخاب تم برای تمام نوشته‌ها'),
            content: SizedBox(
              width: double.maxFinite,
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: themes.length,
                separatorBuilder: (context, index) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final theme = themes[index];
                  return Material(
                    color: Color(theme.backgroundColor),
                    borderRadius: BorderRadius.circular(12),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: Color(theme.textColor),
                        child: Icon(Icons.text_fields, color: Color(theme.backgroundColor)),
                      ),
                      title: Text(theme.name, style: TextStyle(
                        color: Color(theme.textColor),
                        fontFamily: theme.fontFamily,
                        fontWeight: FontWeight.bold,
                      )),
                      subtitle: Text('پیش‌نمایش متن یادداشت', style: TextStyle(
                        color: Color(theme.textColor),
                        fontFamily: theme.fontFamily,
                      )),
                      onTap: () => Navigator.pop(dialogContext, theme),
                    ),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('انصراف'),
              ),
            ],
          ),
        ),
      );
      if (selectedTheme == null || !mounted) return;
    }

    final random = Random();
    globalThemeApplied = !randomize;
    globalNoteTheme = randomize ? null : selectedTheme;
    setState(() {
      for (var i = 0; i < notes.length; i++) {
        final note = notes[i];
        final theme = randomize
            ? themes[random.nextInt(themes.length)]
            : selectedTheme!;
        notes[i] = Note(
          note.id,
          note.title,
          note.body,
          note.updated,
          List<String>.of(note.images),
          theme.backgroundColor,
          theme.textColor,
          theme.fontFamily,
          note.folderId,
          List<String>.of(note.audios),
          note.backgroundImagePath,
        );
        noteBackgroundColors[note.id] = theme.backgroundColor;
        if (featuredNote?.id == note.id) featuredNote = notes[i];
      }
    });
    await repository.saveGlobalThemeApplied(globalThemeApplied);
    await repository.saveGlobalNoteTheme(globalNoteTheme);
    await persist();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(randomize
              ? 'برای هر یادداشت یک تم تصادفی اعمال شد.'
              : 'تم «${selectedTheme!.name}» روی تمام نوشته‌ها اعمال شد.'),
        ),
      );
    }
  }

  Future<void> _changeSelectedNotesTheme() async {
    final selected = _selectedNotes;
    if (selected.isEmpty) return;
    if (themes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تمی برای انتخاب وجود ندارد.')),
      );
      return;
    }
    final chosenTheme = await showDialog<NoteTheme>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('تغییر تم ${selected.length} یادداشت'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: themes.length,
              separatorBuilder: (context, index) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final theme = themes[index];
                return Material(
                  color: Color(theme.backgroundColor),
                  borderRadius: BorderRadius.circular(12),
                  child: ListTile(
                    title: Text(theme.name, style: TextStyle(
                      color: Color(theme.textColor),
                      fontFamily: theme.fontFamily,
                      fontWeight: FontWeight.bold,
                    )),
                    subtitle: Text('نمونه متن یادداشت', style: TextStyle(
                      color: Color(theme.textColor),
                      fontFamily: theme.fontFamily,
                    )),
                    onTap: () => Navigator.pop(dialogContext, theme),
                  ),
                );
              },
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('انصراف')),
          ],
        ),
      ),
    );
    if (chosenTheme == null || !mounted) return;
    final ids = selected.map((note) => note.id).toSet();
    setState(() {
      for (var i = 0; i < notes.length; i++) {
        final note = notes[i];
        if (!ids.contains(note.id)) continue;
        notes[i] = Note(
          note.id, note.title, note.body, DateTime.now(), List.of(note.images),
          chosenTheme.backgroundColor, chosenTheme.textColor, chosenTheme.fontFamily,
          note.folderId, List.of(note.audios), note.backgroundImagePath,
        );
        noteBackgroundColors.remove(note.id);
        if (featuredNote?.id == note.id) featuredNote = notes[i];
      }
      _selectedNoteIds.clear();
    });
    await persist();
  }

  Future<void> _exportSelectedNotes() async {
    final selected = _selectedNotes;
    if (selected.isEmpty) return;
    try {
      final archive = Archive();
      final usedNames = <String>{};
      for (final note in selected) {
        final bytes = await _buildDocx([note]);
        var baseName = (note.title.trim().isEmpty ? 'بدون عنوان' : note.title.trim())
            .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
            .replaceAll(RegExp(r'\s+'), '_');
        if (baseName.length > 72) baseName = baseName.substring(0, 72);
        var filename = '$baseName.docx';
        var suffix = 2;
        while (!usedNames.add(filename.toLowerCase())) {
          filename = '$baseName ($suffix).docx';
          suffix++;
        }
        archive.addFile(ArchiveFile(filename, bytes.length, bytes));
      }
      final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));
      final savedPath = await FilePicker.saveFile(fileName: 'یادداشت‌های_انتخاب‌شده.zip', bytes: zipBytes);
      if (savedPath != null && mounted) setState(_selectedNoteIds.clear);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ساخت خروجی گروهی ناموفق بود: $error')),
        );
      }
    }
  }

  Set<String> _noteImagePaths(Note note) {
    final paths = <String>{
      ...note.images,
      if (note.backgroundImagePath != null) note.backgroundImagePath!,
    };
    if (note.body.startsWith(_quillNoteMarker)) {
      try {
        final operations = jsonDecode(note.body.substring(_quillNoteMarker.length)) as List;
        for (final raw in operations) {
          if (raw is! Map) continue;
          final insert = raw['insert'];
          if (insert is Map && insert['image'] is String) {
            final path = insert['image'] as String;
            if (!path.startsWith('http')) paths.add(path);
          }
        }
      } catch (_) {}
    } else {
      for (final block in _decodeNoteBlocks(note.body)) {
        if (block['type'] == 'image' && block['path'] is String) {
          paths.add(block['path'] as String);
        }
      }
    }
    return paths;
  }

  String _normalizeLocalImagePath(String path) {
    if (!path.startsWith('file://')) return path;
    try {
      return Uri.parse(path).toFilePath();
    } catch (_) {
      return path;
    }
  }

  Future<void> _deleteNoteImageFiles(
    Iterable<Note> source, {
    Set<String> protectedPaths = const <String>{},
  }) async {
    final documents = await getApplicationDocumentsDirectory();
    final ownedPrefix = '${documents.path}${Platform.pathSeparator}';
    final protected = protectedPaths.map(_normalizeLocalImagePath).toSet();
    final paths = source
        .expand(_noteImagePaths)
        .map(_normalizeLocalImagePath)
        .toSet()
      ..removeAll(protected);
    for (final path in paths) {
      if (!path.startsWith(ownedPrefix)) continue;
      final file = File(path);
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (error) {
          debugPrint('Unable to delete trashed image $path: $error');
        }
      }
    }
  }

  Future<void> _openTrash() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => TrashPage(
          entries: List<TrashEntry>.of(trashEntries),
          onRestore: _restoreTrashEntry,
          onDeleteForever: _deleteTrashEntryForever,
          onEmptyTrash: _emptyTrash,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _restoreTrashEntry(TrashEntry entry) async {
    if (entry.isFolder) {
      final folderAlreadyRestored = folders.any(
        (folder) => folder.id == entry.folder!.id,
      );
      final existingIds = notes.map((note) => note.id).toSet();
      final restoredNotes = entry.folderNotes
          .where((note) => !existingIds.contains(note.id))
          .toList();
      setState(() {
        if (!folderAlreadyRestored) folders.add(entry.folder!);
        notes.addAll(restoredNotes);
        if (entry.folderWasPinned) pinnedFolderIds.add(entry.folder!.id);
        pinnedNoteIds.addAll(entry.pinnedNoteIds);
        _assignRandomFeaturedQuote(notes);
      });
      await persistFolders();
      await persist();
      await persistPinnedFolders();
      await persistPinnedNotes();
    } else {
      final note = entry.note!;
      final folderExists = note.folderId == null ||
          folders.any((folder) => folder.id == note.folderId);
      final parentFolderIsInTrash = note.folderId != null &&
          trashEntries.any((item) =>
              item.isFolder && item.folder!.id == note.folderId);
      if (!folderExists && parentFolderIsInTrash) {
        throw StateError('ابتدا پوشه مربوط به این یادداشت را بازیابی کن.');
      }
      final restoredNote = folderExists
          ? note
          : Note(
              note.id,
              note.title,
              note.body,
              note.updated,
              List<String>.of(note.images),
              note.themeColor,
              note.themeTextColor,
              note.themeFontFamily,
              null,
              List<String>.of(note.audios),
              note.backgroundImagePath,
            );
      final noteAlreadyRestored = notes.any((item) => item.id == note.id);
      setState(() {
        if (!noteAlreadyRestored) notes.add(restoredNote);
        if (entry.pinnedNoteIds.contains(note.id)) {
          pinnedNoteIds.add(note.id);
        }
        _assignRandomFeaturedQuote(notes);
      });
      await persist();
      await persistPinnedNotes();
    }
    trashEntries.removeWhere((item) => item.id == entry.id);
    await persistTrash();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            entry.isFolder
                ? 'پوشه و یادداشت‌های آن بازیابی شدند.'
                : (entry.note!.folderId != null &&
                        !folders.any((folder) => folder.id == entry.note!.folderId)
                    ? 'یادداشت بازیابی شد و چون پوشه‌اش در دسترس نبود، به بدون موضوع منتقل شد.'
                    : 'یادداشت بازیابی شد.'),
          ),
        ),
      );
    }
  }

  Future<void> _deleteTrashEntryForever(TrashEntry entry) async {
    final deletedNotes = entry.isFolder ? entry.folderNotes : <Note>[entry.note!];
    final protectedNotes = <Note>[
      ...notes,
      for (final other in trashEntries)
        if (other.id != entry.id)
          if (other.isFolder) ...other.folderNotes else other.note!,
    ];
    trashEntries.removeWhere((item) => item.id == entry.id);
    await persistTrash();
    await _deleteNoteImageFiles(
      deletedNotes,
      protectedPaths: protectedNotes.expand(_noteImagePaths).toSet(),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('مورد برای همیشه حذف شد.')),
      );
    }
  }

  Future<void> _emptyTrash() async {
    final allTrashedNotes = <Note>[
      for (final entry in trashEntries)
        if (entry.isFolder) ...entry.folderNotes else entry.note!,
    ];
    final protectedPaths = notes.expand(_noteImagePaths).toSet();
    trashEntries.clear();
    await persistTrash();
    await _deleteNoteImageFiles(
      allTrashedNotes,
      protectedPaths: protectedPaths,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('سطل زباله تخلیه شد.')),
      );
    }
  }

  Future<void> _moveNoteToTrash(Note note) async {
    final entry = TrashEntry(
      id: 'note-${note.id}-${DateTime.now().microsecondsSinceEpoch}',
      deletedAt: DateTime.now(),
      note: note,
      pinnedNoteIds: pinnedNoteIds.contains(note.id) ? [note.id] : const [],
    );
    trashEntries.add(entry);
    await persistTrash();
    setState(() {
      notes.removeWhere((item) => item.id == note.id);
      pinnedNoteIds.remove(note.id);
      if (featuredNote?.id == note.id) _assignRandomFeaturedQuote(notes);
    });
    await persist();
    await persistPinnedNotes();
  }

  Future<void> _moveFolderToTrash(NoteFolder folder) async {
    final folderNotes = notes.where((note) => note.folderId == folder.id).toList();
    final entry = TrashEntry(
      id: 'folder-${folder.id}-${DateTime.now().microsecondsSinceEpoch}',
      deletedAt: DateTime.now(),
      folder: folder,
      folderNotes: folderNotes,
      folderWasPinned: pinnedFolderIds.contains(folder.id),
      pinnedNoteIds: folderNotes
          .where((note) => pinnedNoteIds.contains(note.id))
          .map((note) => note.id)
          .toList(),
    );
    trashEntries.add(entry);
    await persistTrash();
    setState(() {
      folders.removeWhere((item) => item.id == folder.id);
      notes.removeWhere((note) => note.folderId == folder.id);
      pinnedFolderIds.remove(folder.id);
      pinnedNoteIds.removeAll(entry.pinnedNoteIds);
      if (selectedFolderId == folder.id) {
        selectedFolderId = null;
        showUnfiledOnly = true;
        showAllNotes = false;
      }
      if (featuredNote != null && folderNotes.any((note) => note.id == featuredNote!.id)) {
        _assignRandomFeaturedQuote(notes);
      }
    });
    await persistFolders();
    await persist();
    await persistPinnedFolders();
    await persistPinnedNotes();
  }

  Future<void> remove(Note n) async {
    await removeWithResult(n);
  }

  Future<bool> removeWithResult(Note n) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('انتقال یادداشت به سطل زباله؟'),
        content: const Text('یادداشت به همراه تصاویرش به سطل زباله منتقل می‌شود و قابل بازیابی خواهد بود.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('انتقال به سطل زباله'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return false;
    await _moveNoteToTrash(n);
    return true;
  }

  String _xmlEscape(String value) => value.replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;').replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;').replaceAll("'", '&apos;');

  List<Map<String, dynamic>> _deltaForNote(Note note) {
    const marker = '__quill_note_v1__';
    if (note.body.startsWith(marker)) {
      try { return (jsonDecode(note.body.substring(marker.length)) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList(); } catch (_) {}
    }
    final legacy = _decodeNoteBlocks(note.body);
    final ops = <Map<String, dynamic>>[];
    for (final item in legacy) {
      if (item['type'] == 'image') { ops.add({'insert': {'image': item['path']}}); ops.add({'insert': '\n'}); }
      else { ops.add({'insert': '${item['text'] as String? ?? ''}\n'}); }
    }
    return ops;
  }

  String _docxRun(String value, Map attributes) {
    if (value.isEmpty) return '';
    final props = StringBuffer();
    if (attributes['bold'] == true) props.write('<w:b/>');
    if (attributes['italic'] == true) props.write('<w:i/>');
    if (attributes['underline'] == true) props.write('<w:u w:val="single"/>');
    if (attributes['strike'] == true) props.write('<w:strike/>');
    final color = attributes['color'];
    if (color is String && RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(color)) props.write('<w:color w:val="$color"/>');
    final background = attributes['background'];
    if (background is String && RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(background)) props.write('<w:shd w:fill="$background"/>');
    final size = double.tryParse('${attributes['size'] ?? ''}');
    if (size != null) { final half = (size * 2).round(); props.write('<w:sz w:val="$half"/><w:szCs w:val="$half"/>'); }
    final font = attributes['font'];
    if (font is String && font.isNotEmpty) props.write('<w:rFonts w:ascii="${_xmlEscape(font)}" w:hAnsi="${_xmlEscape(font)}" w:eastAsia="${_xmlEscape(font)}"/>');
    final rPr = props.isEmpty ? '' : '<w:rPr>${props.toString()}</w:rPr>';
    return '<w:r>$rPr<w:t xml:space="preserve">${_xmlEscape(value)}</w:t></w:r>';
  }

  String _docxImageDrawing(String relationshipId) => '<w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="4572000" cy="3048000"/><wp:docPr id="1" name="Embedded image"/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="0" name="image"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="$relationshipId"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="4572000" cy="3048000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>';

  Future<Uint8List> _buildDocx(List<Note> selected) async {
    final archive = Archive();
    final media = <String, List<int>>{};
    final relationships = <String>[];
    var imageIndex = 0;
    final paragraphs = <String>[];
    for (final note in selected) {
      paragraphs.add('<w:p><w:pPr><w:pStyle w:val="Title"/></w:pPr>${_docxRun(note.title.isEmpty ? 'بدون عنوان' : note.title, {'bold': true, 'size': 20})}</w:p>');
      var runs = StringBuffer();
      var paragraphAttributes = <String, dynamic>{};
      void flushParagraph() {
        final pPr = StringBuffer();
        final header = paragraphAttributes['header'];
        if (header == 1 || header == 2 || header == 3) pPr.write('<w:pStyle w:val="Heading$header"/>');
        final align = paragraphAttributes['align'];
        if (align == 'center' || align == 'right' || align == 'left' || align == 'justify') pPr.write('<w:jc w:val="$align"/>');
        final listType = paragraphAttributes['list'];
        if (listType == 'bullet' || listType == 'ordered') pPr.write('<w:numPr><w:ilvl w:val="0"/><w:numId w:val="${listType == 'ordered' ? 2 : 1}"/></w:numPr>');
        paragraphs.add('<w:p>${pPr.isEmpty ? '' : '<w:pPr>${pPr.toString()}</w:pPr>'}${runs.toString()}</w:p>');
        runs = StringBuffer();
        paragraphAttributes = <String, dynamic>{};
      }
      for (final operation in _deltaForNote(note)) {
        final insert = operation['insert'];
        final attrs = operation['attributes'] is Map ? Map<String, dynamic>.from(operation['attributes'] as Map) : <String, dynamic>{};
        if (insert is String) {
          paragraphAttributes.addAll(attrs);
          final pieces = insert.split('\n');
          for (var i = 0; i < pieces.length; i++) {
            if (pieces[i].isNotEmpty) runs.write(_docxRun(pieces[i], attrs));
            if (i < pieces.length - 1) flushParagraph();
          }
        } else if (insert is Map && insert['image'] is String) {
          final path = insert['image'] as String;
          final file = File(path);
          if (await file.exists()) {
            final ext = path.toLowerCase().endsWith('.png') ? 'png' : path.toLowerCase().endsWith('.gif') ? 'gif' : 'jpg';
            final name = 'image${++imageIndex}.$ext';
            media['word/media/$name'] = await file.readAsBytes();
            final rid = 'rIdImage$imageIndex';
            relationships.add('<Relationship Id="$rid" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/$name"/>');
            runs.write(_docxImageDrawing(rid));
          }        }      }
      if (runs.isNotEmpty) flushParagraph();
      paragraphs.add('<w:p/>');
    }
    for (final entry in media.entries) {
      archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }
    final document = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>${paragraphs.join()}<w:sectPr/></w:body></w:document>';
    final contentTypes = '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="jpg" ContentType="image/jpeg"/><Default Extension="png" ContentType="image/png"/><Default Extension="gif" ContentType="image/gif"/><Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>';
    final rootRels = '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>';
    relationships.add('<Relationship Id="rIdNumbering" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>');
    final docRels = '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${relationships.join()}</Relationships>';
    final numbering = '<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="singleLevel"/><w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="•"/><w:lvlJc w:val="right"/><w:pPr><w:tabs><w:tab w:val="num" w:pos="720"/></w:tabs><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum><w:abstractNum w:abstractNumId="1"><w:multiLevelType w:val="singleLevel"/><w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/><w:lvlJc w:val="right"/><w:pPr><w:tabs><w:tab w:val="num" w:pos="720"/></w:tabs><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl></w:abstractNum><w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num><w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num></w:numbering>';
    archive
      ..addFile(ArchiveFile('[Content_Types].xml', contentTypes.length, utf8.encode(contentTypes)))
      ..addFile(ArchiveFile('_rels/.rels', rootRels.length, utf8.encode(rootRels)))
      ..addFile(ArchiveFile('word/_rels/document.xml.rels', docRels.length, utf8.encode(docRels)))
      ..addFile(ArchiveFile('word/numbering.xml', numbering.length, utf8.encode(numbering)))
      ..addFile(ArchiveFile('word/document.xml', document.length, utf8.encode(document)));
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  Future<void> exportDocx(List<Note> selected) async {
    if (selected.isEmpty) return;
    final bytes = await _buildDocx(selected);
    final name = selected.length == 1
        ? '${(selected.first.title.isEmpty ? 'note' : selected.first.title).replaceAll(RegExp(r'[^\w\-آ-ی]'), '_')}.docx'
        : 'notebook_export.docx';
    try {
      await FilePicker.saveFile(fileName: name, bytes: bytes);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ذخیره فایل Word انجام نشد: $e')));
    }
  }

  Future<Note?> _noteFromDocx(PlatformFile file) async {
    final bytes = await file.readAsBytes();
    final zip = ZipDecoder().decodeBytes(bytes);
    final documentFile = zip.findFile('word/document.xml');
    if (documentFile == null) return null;
    final xml = XmlDocument.parse(utf8.decode(documentFile.content as List<int>));
    final relsFile = zip.findFile('word/_rels/document.xml.rels');
    final relationships = <String, String>{};
    if (relsFile != null) {
      final rels = XmlDocument.parse(utf8.decode(relsFile.content as List<int>));
      for (final rel in rels.descendants.whereType<XmlElement>().where((e) => e.name.local == 'Relationship')) {
        final id = rel.attributes.where((a) => a.name.local == 'Id').map((a) => a.value).firstOrNull;
        final target = rel.attributes.where((a) => a.name.local == 'Target').map((a) => a.value).firstOrNull;
        if (id != null && target != null) relationships[id] = target;
      }
    }
    final numberingFormats = <String, String>{};
    final numberingFile = zip.findFile('word/numbering.xml');
    if (numberingFile != null) {
      final numberingXml = XmlDocument.parse(utf8.decode(numberingFile.content as List<int>));
      final abstractFormats = <String, String>{};
      for (final item in numberingXml.descendants.whereType<XmlElement>().where((e) => e.name.local == 'abstractNum')) {
        final abstractId = item.attributes.where((a) => a.name.local == 'abstractNumId').map((a) => a.value).firstOrNull;
        final format = item.descendants.whereType<XmlElement>().where((e) => e.name.local == 'numFmt').firstOrNull?.attributes.where((a) => a.name.local == 'val').map((a) => a.value).firstOrNull;
        if (abstractId != null && format != null) abstractFormats[abstractId] = format;
      }
      for (final item in numberingXml.descendants.whereType<XmlElement>().where((e) => e.name.local == 'num')) {
        final numId = item.attributes.where((a) => a.name.local == 'numId').map((a) => a.value).firstOrNull;
        final abstractId = item.descendants.whereType<XmlElement>().where((e) => e.name.local == 'abstractNumId').firstOrNull?.attributes.where((a) => a.name.local == 'val').map((a) => a.value).firstOrNull;
        if (numId != null && abstractId != null && abstractFormats.containsKey(abstractId)) numberingFormats[numId] = abstractFormats[abstractId]!;
      }
    }
    final imageDirRoot = await getApplicationDocumentsDirectory();
    final imageDir = Directory('${imageDirRoot.path}/notebook_images');
    if (!await imageDir.exists()) await imageDir.create(recursive: true);
    final operations = <Map<String, dynamic>>[];
    final imagePaths = <String>[];
    final paragraphs = xml.descendants.whereType<XmlElement>().where((e) => e.name.local == 'p').toList();
    // Use the source filename as the note title and retain every paragraph
    // from the DOCX document in the note body.
    final importedTitle = file.name
        .replaceFirst(RegExp(r'\.docx$', caseSensitive: false), '')
        .trim();
    for (final paragraph in paragraphs) {
      final pPr = paragraph.children.whereType<XmlElement>().where((e) => e.name.local == 'pPr').firstOrNull;
      final lineAttrs = <String, dynamic>{};
      if (pPr != null) {
        final style = pPr.descendants.whereType<XmlElement>().where((e) => e.name.local == 'pStyle').firstOrNull;
        final styleVal = style?.attributes.where((a) => a.name.local == 'val').map((a) => a.value).firstOrNull ?? '';
        final heading = RegExp(r'Heading([1-3])', caseSensitive: false).firstMatch(styleVal);
        if (heading != null) lineAttrs['header'] = int.parse(heading.group(1)!);
        final jc = pPr.descendants.whereType<XmlElement>().where((e) => e.name.local == 'jc').firstOrNull;
        final align = jc?.attributes.where((a) => a.name.local == 'val').map((a) => a.value).firstOrNull;
        if (align != null) lineAttrs['align'] = align;
        final numId = pPr.descendants.whereType<XmlElement>().where((e) => e.name.local == 'numId').firstOrNull?.attributes.where((a) => a.name.local == 'val').map((a) => a.value).firstOrNull;
        if (numId != null) { final format = numberingFormats[numId]; lineAttrs['list'] = format == null || format == 'bullet' ? 'bullet' : 'ordered'; }
      }
      for (final run in paragraph.descendants.whereType<XmlElement>().where((e) => e.name.local == 'r')) {
        final rPr = run.children.whereType<XmlElement>().where((e) => e.name.local == 'rPr').firstOrNull;
        final attrs = <String, dynamic>{};
        if (rPr != null) {
          if (rPr.descendants.whereType<XmlElement>().any((e) => e.name.local == 'b')) attrs['bold'] = true;
          if (rPr.descendants.whereType<XmlElement>().any((e) => e.name.local == 'i')) attrs['italic'] = true;
          if (rPr.descendants.whereType<XmlElement>().any((e) => e.name.local == 'u')) attrs['underline'] = true;
          if (rPr.descendants.whereType<XmlElement>().any((e) => e.name.local == 'strike')) attrs['strike'] = true;
          final color = rPr.descendants.whereType<XmlElement>().where((e) => e.name.local == 'color').firstOrNull;
          final colorValue = color?.attributes.where((a) => a.name.local == 'val').map((a) => a.value).firstOrNull;
          if (colorValue != null && RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(colorValue)) attrs['color'] = colorValue;
          final shade = rPr.descendants.whereType<XmlElement>().where((e) => e.name.local == 'shd').firstOrNull;
          final shadeValue = shade?.attributes.where((a) => a.name.local == 'fill').map((a) => a.value).firstOrNull;
          if (shadeValue != null && RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(shadeValue)) attrs['background'] = shadeValue;
          final size = rPr.descendants.whereType<XmlElement>().where((e) => e.name.local == 'sz').firstOrNull;
          final sizeValue = size?.attributes.where((a) => a.name.local == 'val').map((a) => a.value).firstOrNull;
          if (sizeValue != null) { final parsed = int.tryParse(sizeValue); if (parsed != null) attrs['size'] = (parsed / 2).toString(); }
          final fonts = rPr.descendants.whereType<XmlElement>().where((e) => e.name.local == 'rFonts').firstOrNull;
          final fontValue = fonts?.attributes.where((a) => a.name.local == 'ascii').map((a) => a.value).firstOrNull;
          if (fontValue != null) attrs['font'] = fontValue;
        }
        for (final textElement in run.descendants.whereType<XmlElement>().where((e) => e.name.local == 't')) {
          if (textElement.innerText.isNotEmpty) operations.add({'insert': textElement.innerText, if (attrs.isNotEmpty) 'attributes': attrs});
        }
        for (final blip in run.descendants.whereType<XmlElement>().where((e) => e.name.local == 'blip')) {
          final rid = blip.attributes.where((a) => a.name.local == 'embed').map((a) => a.value).firstOrNull;
          final target = rid == null ? null : relationships[rid];
          if (target == null) continue;
          final mediaPath = target.startsWith('/') ? target.substring(1) : target.startsWith('../') ? 'word/${target.substring(3)}' : 'word/$target';
          final normalized = mediaPath;
          final mediaFile = zip.findFile(normalized) ?? zip.findFile(mediaPath);
          if (mediaFile == null) continue;
          final ext = normalized.contains('.') ? normalized.substring(normalized.lastIndexOf('.')) : '.png';
          final path = '${imageDir.path}/imported_${DateTime.now().microsecondsSinceEpoch}_${imagePaths.length}$ext';
          await File(path).writeAsBytes(mediaFile.content as List<int>);
          imagePaths.add(path);
          operations.add({'insert': {'image': path}});
        }
      }
      operations.add({'insert': '\n', if (lineAttrs.isNotEmpty) 'attributes': lineAttrs});
    }
    if (operations.isEmpty) operations.add({'insert': '\n'});
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    return Note(id, importedTitle, '__quill_note_v1__${jsonEncode(operations)}', DateTime.now(), imagePaths);
  }

  Future<void> importDocx() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['docx'],
      );
      if (files.isEmpty) return;      final imported = <Note>[];
      final failures = <String>[];
      for (final file in files) {
        try {
          final note = await _noteFromDocx(file);
          if (note != null) {
            imported.add(note);
          } else {
            failures.add(file.name);
          }
        } catch (error) {
          debugPrint('DOCX import failed for ${file.name}: $error');
          failures.add(file.name);
        }
      }
      if (imported.isNotEmpty) {
        setState(() => notes.addAll(imported));
        await persist();
      }
      if (mounted) {
        final message = failures.isEmpty
            ? '${imported.length} فایل Word با موفقیت وارد شد'
            : '${imported.length} فایل وارد شد؛ ${failures.length} فایل ناموفق بود: ${failures.take(2).join('، ')}';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    } catch (error) {
      debugPrint('DOCX import selection failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ورود فایل‌ها انجام نشد: $error')),
        );
      }
    }
  }

  Note _remapBackupNote(Note note, Map<String, String> restoredPaths) {
    var body = note.body;
    if (note.body.startsWith(_quillNoteMarker)) {
      final delta = (jsonDecode(note.body.substring(_quillNoteMarker.length)) as List)
          .map((rawOp) {
        final op = Map<String, dynamic>.from(rawOp as Map);
        if (op['insert'] is Map) {
          final insert = Map<String, dynamic>.from(op['insert'] as Map);
          final image = insert['image'];
          if (image is String && restoredPaths.containsKey(image)) {
            op['insert'] = {...insert, 'image': restoredPaths[image]};
          }
        }
        return op;
      }).toList();
      body = '$_quillNoteMarker${jsonEncode(delta)}';
    } else if (note.body.startsWith(_legacyRichNoteMarker)) {
      final blocks = _decodeNoteBlocks(note.body).map((block) {
        final path = block['path'];
        if (block['type'] == 'image' && path is String && restoredPaths.containsKey(path)) {
          return {...block, 'path': restoredPaths[path]};
        }
        return block;
      }).toList();
      body = '$_legacyRichNoteMarker${jsonEncode(blocks)}';
    }
    return Note(
      note.id,
      note.title,
      body,
      note.updated,
      note.images.map((path) => restoredPaths[path] ?? path).toList(),
      note.themeColor,
      note.themeTextColor,
      note.themeFontFamily,
      note.folderId,
      note.audios,
      note.backgroundImagePath == null
          ? null
          : (restoredPaths[note.backgroundImagePath] ?? note.backgroundImagePath),
    );
  }

  Future<void> createBackup() async {
    try {
      final imageData = <String, String>{};
      final backupNotes = <Note>[
        ...notes,
        for (final entry in trashEntries)
          if (entry.isFolder) ...entry.folderNotes else entry.note!,
      ];
      for (final note in backupNotes) {
        for (final path in _noteImagePaths(note)) {
          final file = File(path);
          if (await file.exists()) {
            imageData[path] = base64Encode(await file.readAsBytes());
          }
        }
      }
      final backup = jsonEncode({
        'format': 'persian_notebook_backup', 'version': 1,
        'createdAt': DateTime.now().toIso8601String(),
        'notes': notes.map((n) => n.toJson()).toList(),
        'trashEntries': trashEntries.map((entry) => entry.toJson()).toList(),
        'folders': folders.map((f) => f.toJson()).toList(),
        'pinnedNoteIds': pinnedNoteIds.toList(),
        'pinnedFolderIds': pinnedFolderIds.toList(),
        'themes': themes.map((t) => t.toJson()).toList(),
        'textColorPalette': textColorPalette,
        'images': imageData,
      });
      await FilePicker.saveFile(fileName: 'notebook_backup.json',
          bytes: Uint8List.fromList(utf8.encode(backup)));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ساخت نسخه پشتیبان ناموفق بود: $e')));
    }
  }

  Future<void> restoreBackup() async {
    try {
      final confirmed = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
        title: const Text('بازیابی نسخه پشتیبان؟'),
        content: const Text('یادداشت‌ها، پوشه‌ها، تم‌ها و سطل زباله فعلی با اطلاعات فایل پشتیبان جایگزین می‌شوند.'),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('انصراف')), FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('ادامه'))],
      ));
      if (confirmed != true) return;
      final file = await FilePicker.pickFile(type: FileType.custom,
          allowedExtensions: ['json']);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      if (data['format'] != 'persian_notebook_backup' || data['version'] != 1) {
        throw const FormatException('فرمت فایل پشتیبان معتبر نیست');
      }
      final dir = await getApplicationDocumentsDirectory();
      final imageDir = Directory('${dir.path}/notebook_images');
      if (!await imageDir.exists()) await imageDir.create(recursive: true);
      final restoredPaths = <String, String>{};
      final images = Map<String, dynamic>.from(data['images'] ?? {});
      for (final entry in images.entries) {
        final oldPath = entry.key;
        final extension = oldPath.contains('.') ? oldPath.substring(oldPath.lastIndexOf('.')) : '.jpg';
        final newPath = '${imageDir.path}/restored_${DateTime.now().microsecondsSinceEpoch}_${restoredPaths.length}$extension';
        await File(newPath).writeAsBytes(base64Decode(entry.value as String));
        restoredPaths[oldPath] = newPath;
      }
      final restoredNotes = (data['notes'] as List)
          .map((raw) => _remapBackupNote(
                Note.fromJson(Map<String, dynamic>.from(raw)),
                restoredPaths,
              ))
          .toList();
      final restoredTrashEntries = (data['trashEntries'] as List? ?? const [])
          .map((raw) => TrashEntry.fromJson(Map<String, dynamic>.from(raw)))
          .map((entry) => entry.isFolder
              ? TrashEntry(
                  id: entry.id,
                  deletedAt: entry.deletedAt,
                  folder: entry.folder,
                  folderNotes: entry.folderNotes
                      .map((note) => _remapBackupNote(note, restoredPaths))
                      .toList(),
                  folderWasPinned: entry.folderWasPinned,
                  pinnedNoteIds: entry.pinnedNoteIds,
                )
              : TrashEntry(
                  id: entry.id,
                  deletedAt: entry.deletedAt,
                  note: _remapBackupNote(entry.note!, restoredPaths),
                  pinnedNoteIds: entry.pinnedNoteIds,
                ))
          .toList();
      setState(() {
        notes..clear()..addAll(restoredNotes);
        trashEntries..clear()..addAll(restoredTrashEntries);
        folders..clear()..addAll((data['folders'] as List? ?? []).map((e) => NoteFolder.fromJson(Map<String, dynamic>.from(e))));
        themes..clear()..addAll((data['themes'] as List? ?? []).map((e) => NoteTheme.fromJson(Map<String, dynamic>.from(e))));
        if (themes.isEmpty) themes.addAll(defaultThemes);
        selectedFolderId = null;
        showUnfiledOnly = true;
        showAllNotes = false;
        showPinnedOnly = false;
        pinnedNoteIds..clear()..addAll(List<String>.from(data['pinnedNoteIds'] ?? const []));
        pinnedFolderIds..clear()..addAll(List<String>.from(data['pinnedFolderIds'] ?? const []));
        textColorPalette..clear()..addAll(List<int>.from(data['textColorPalette'] ?? const []));
      });
      await persist(); await persistFolders(); await persistThemes();
      await persistTrash();
      await persistPinnedNotes(); await persistPinnedFolders();
      await repository.saveTextColorPalette(textColorPalette);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('نسخه پشتیبان با موفقیت بازیابی شد')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('بازیابی نسخه پشتیبان ناموفق بود: $e')));
    }
  }

  Future<void> playNoteAudio(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('فایل ویس پیدا نشد.')),
        );
      }
      return;
    }
    try {
      if (currentlyPlayingAudio == path && noteAudioPlayer.state == PlayerState.playing) {
        await noteAudioPlayer.pause();
        if (mounted) setState(() => currentlyPlayingAudio = null);
        return;
      }
      await noteAudioPlayer.stop();
      if (!mounted) return;
      setState(() => currentlyPlayingAudio = path);
      await noteAudioPlayer.play(DeviceFileSource(path));
    } catch (error) {
      if (mounted) {
        setState(() => currentlyPlayingAudio = null);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('پخش ویس ناموفق بود: $error')),
        );
      }
    }
  }

  Future<NoteTheme?> changeNoteTheme(Note note) async {
    if (themes.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('هنوز تمی برای انتخاب وجود ندارد.')),
        );
      }
      return null;
    }

    final selectedTheme = await showDialog<NoteTheme>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('انتخاب تم یادداشت'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: themes.length,
              separatorBuilder: (context, index) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final theme = themes[index];
                final isSelected = note.themeColor == theme.backgroundColor &&
                    note.themeTextColor == theme.textColor &&
                    note.themeFontFamily == theme.fontFamily;
                return Material(
                  color: Color(theme.backgroundColor),
                  borderRadius: BorderRadius.circular(12),
                  child: ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        color: isSelected
                            ? Theme.of(context).colorScheme.primary
                            : Color(theme.textColor).withValues(alpha: .18),
                        width: isSelected ? 2 : 1,
                      ),
                    ),
                    leading: CircleAvatar(
                      backgroundColor: Color(theme.textColor),
                      child: Icon(Icons.text_fields, color: Color(theme.backgroundColor)),
                    ),
                    title: Text(
                      theme.name,
                      style: TextStyle(
                        color: Color(theme.textColor),
                        fontFamily: theme.fontFamily,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      'پیش‌نمایش متن یادداشت',
                      style: TextStyle(
                        color: Color(theme.textColor).withValues(alpha: .75),
                        fontFamily: theme.fontFamily,
                      ),
                    ),
                    trailing: isSelected
                        ? Icon(Icons.check_circle, color: Color(theme.textColor))
                        : null,
                    onTap: () => Navigator.pop(dialogContext, theme),
                  ),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('انصراف'),
            ),
          ],
        ),
      ),
    );

    if (selectedTheme == null || !mounted) return null;
    final index = notes.indexWhere((item) => item.id == note.id);
    if (index < 0) return null;
    final current = notes[index];
    setState(() {
      notes[index] = Note(
        current.id,
        current.title,
        current.body,
        DateTime.now(),
        List<String>.of(current.images),
        selectedTheme.backgroundColor,
        selectedTheme.textColor,
        selectedTheme.fontFamily,
        current.folderId,
        List<String>.of(current.audios),
        current.backgroundImagePath,
      );
      noteBackgroundColors.remove(current.id);
      if (featuredNote?.id == current.id) featuredNote = notes[index];
    });
    await persist();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تم «${selectedTheme.name}» برای این یادداشت اعمال شد.')),
      );
    }
    return selectedTheme;
  }

  Future<void> showNoteMenu(
    Note note, {
    Future<void> Function()? onSave,
    VoidCallback? onEdit,
    Future<Note?> Function(Note note)? onMove,
    Future<bool> Function(Note note)? onDelete,
    ValueChanged<NoteTheme>? onTheme,
    required BuildContext anchorContext,
  }) async {
    final overlay = Overlay.of(anchorContext).context.findRenderObject() as RenderBox;
    final anchor = anchorContext.findRenderObject() as RenderBox;
    final anchorRect = Rect.fromPoints(
      anchor.localToGlobal(Offset.zero, ancestor: overlay),
      anchor.localToGlobal(anchor.size.bottomRight(Offset.zero), ancestor: overlay),
    );
    final selected = await showMenu<String>(
      context: anchorContext,
      position: RelativeRect.fromRect(anchorRect, Offset.zero & overlay.size),
      constraints: const BoxConstraints(minWidth: 184, maxWidth: 224),
      items: [
        if (onEdit != null)
          const PopupMenuItem<String>(
            value: 'edit',
            height: 38,
            padding: EdgeInsets.symmetric(horizontal: 10),
            child: _CompactNoteMenuItem(icon: Icons.edit_outlined, label: 'ویرایش'),
          ),
        if (onSave != null)
          const PopupMenuItem<String>(
            value: 'save',
            height: 38,
            padding: EdgeInsets.symmetric(horizontal: 10),
            child: _CompactNoteMenuItem(icon: Icons.save_outlined, label: 'ذخیره یادداشت'),
          ),
        PopupMenuItem<String>(
          value: 'pin',
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: _CompactNoteMenuItem(
            icon: pinnedNoteIds.contains(note.id) ? Icons.push_pin : Icons.push_pin_outlined,
            label: pinnedNoteIds.contains(note.id) ? 'برداشتن سنجاق یادداشت' : 'سنجاق کردن یادداشت',
          ),
        ),
        const PopupMenuItem<String>(
          value: 'export',
          height: 38,
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: _CompactNoteMenuItem(icon: Icons.file_download_outlined, label: 'خروجی Word'),
        ),
        const PopupMenuItem<String>(
          value: 'import',
          height: 38,
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: _CompactNoteMenuItem(icon: Icons.file_open_outlined, label: 'وارد کردن فایل Word'),
        ),
        const PopupMenuItem<String>(
          value: 'theme',
          height: 38,
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: _CompactNoteMenuItem(icon: Icons.palette_outlined, label: 'تغییر تم'),
        ),
        const PopupMenuItem<String>(
          value: 'move',
          height: 38,
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: _CompactNoteMenuItem(icon: Icons.drive_file_move_outline, label: 'انتقال به پوشه'),
        ),
        const PopupMenuItem<String>(
          value: 'delete',
          height: 38,
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: _CompactNoteMenuItem(icon: Icons.delete_outline, label: 'انتقال به سطل زباله', isDestructive: true),
        ),
      ],
    );

    if (!mounted || selected == null) return;
    switch (selected) {
      case 'edit':
        onEdit?.call();
        break;
      case 'save':
        await onSave?.call();
        break;
      case 'pin':
        await togglePinnedNote(note);
        break;
      case 'export':
        await exportDocx([note]);
        break;
      case 'import':
        await importDocx();
        break;
      case 'theme':
        final selectedTheme = await changeNoteTheme(note);
        if (selectedTheme != null) onTheme?.call(selectedTheme);
        break;
      case 'move':
        if (onMove != null) {
          await onMove(note);
        } else {
          await moveNote(note);
        }
        break;
      case 'delete':
        final deleted = onDelete != null
            ? await onDelete(note)
            : await removeWithResult(note);
        if (deleted) break;
        break;
    }
  }

  Widget _buildFolderListPanel() {
    final visibleFolders = List<NoteFolder>.of(folders)
      ..sort((a, b) {
        final pinOrder = (pinnedFolderIds.contains(b.id) ? 1 : 0)
            .compareTo(pinnedFolderIds.contains(a.id) ? 1 : 0);
        return pinOrder != 0 ? pinOrder : a.name.compareTo(b.name);
      });
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 12,
      color: scheme.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Row(
              children: [
                const Spacer(),
                const Text('انتخاب پوشه', style: TextStyle(fontWeight: FontWeight.w600)),
                IconButton(
                  tooltip: 'بستن فهرست پوشه‌ها',
                  onPressed: () => setState(() => _showFolderList = false),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              children: [
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.notes_outlined),
                  title: const Text('همه یادداشت‌ها'),
                  selected: showAllNotes && !showPinnedOnly,
                  onTap: () => setState(() {
                    selectedFolderId = null;
                    showUnfiledOnly = false;
                    showAllNotes = true;
                    showPinnedOnly = false;
                    _showFolderList = false;
                  }),
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.inbox_outlined),
                  title: const Text('بدون موضوع'),
                  selected: showUnfiledOnly && !showPinnedOnly,
                  onTap: () => setState(() {
                    selectedFolderId = null;
                    showUnfiledOnly = true;
                    showAllNotes = false;
                    showPinnedOnly = false;
                    _showFolderList = false;
                  }),
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.push_pin_outlined),
                  title: const Text('سنجاق‌شده‌ها'),
                  selected: showPinnedOnly,
                  onTap: () => setState(() {
                    selectedFolderId = null;
                    showUnfiledOnly = false;
                    showAllNotes = false;
                    showPinnedOnly = true;
                    _showFolderList = false;
                  }),
                ),
                const Divider(height: 1),
                for (final folder in visibleFolders)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      pinnedFolderIds.contains(folder.id)
                          ? Icons.push_pin_rounded
                          : Icons.folder_outlined,
                    ),
                    title: Text(folder.name),
                    selected: selectedFolderId == folder.id && !showPinnedOnly,
                    onTap: () => setState(() {
                      selectedFolderId = folder.id;
                      showUnfiledOnly = false;
                      showAllNotes = false;
                      showPinnedOnly = false;
                      _showFolderList = false;
                    }),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String date(DateTime d) => '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  @override
  void dispose(){
    _cancelNoteHold();
    _smartQuoteHoldTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    search.dispose();
    noteAudioPlayer.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context){
    final items=filtered;
    return Directionality(textDirection:TextDirection.rtl,child:Scaffold(
      appBar: AppBar(
        title: _selectionMode
            ? Text('${_selectedNoteIds.length} یادداشت انتخاب‌شده', style: const TextStyle(fontWeight: FontWeight.bold))
            : null,
        leading: _selectionMode
            ? IconButton(tooltip: 'لغو انتخاب', onPressed: _clearSelection, icon: const Icon(Icons.close))
            : null,
        actions: _selectionMode
            ? [
                IconButton(tooltip: 'انتخاب همه', onPressed: _selectAllVisibleNotes, icon: const Icon(Icons.select_all)),
                IconButton(tooltip: 'تغییر تم گروهی', onPressed: _changeSelectedNotesTheme, icon: const Icon(Icons.palette_outlined)),
                IconButton(tooltip: 'انتقال گروهی', onPressed: _moveSelectedNotes, icon: const Icon(Icons.drive_file_move_outline)),
                IconButton(tooltip: 'خروجی گروهی DOCX', onPressed: _exportSelectedNotes, icon: const Icon(Icons.archive_outlined)),
                IconButton(tooltip: 'حذف گروهی', onPressed: _deleteSelectedNotes, icon: const Icon(Icons.delete_outline, color: Colors.red)),
              ]
            : [
                IconButton(
                  tooltip: 'مدیریت موضوعات',
                  onPressed: loading ? null : _openStructureManager,
                  icon: const Icon(Icons.account_tree_outlined),
                ),
                IconButton(
                  tooltip: 'مدیریت پوشه‌ها',
                  onPressed: loading ? null : manageFolders,
                  icon: const Icon(Icons.folder_special_outlined),
                ),
                IconButton(
                  tooltip: isSearchExpanded ? 'بستن جستجو' : 'جستجو',
                  onPressed: () => setState(() {
                    isSearchExpanded = !isSearchExpanded;
                    if (!isSearchExpanded) search.clear();
                  }),
                  icon: Icon(isSearchExpanded ? Icons.close : Icons.search),
                ),
                IconButton(tooltip: 'تنظیمات', onPressed: _openSettingsMenu, icon: const Icon(Icons.settings_outlined)),
              ],
      ),
      // In this RTL page, startFloat anchors the action group to the
      // physical right edge. The first child is therefore the rightmost one.
      floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(right: 10, bottom: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_showFolderList)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width - 20,
                ),
                child: SizedBox(
                  width: 320,
                  child: _buildFolderListPanel(),
                ),
              ),
            if (_showFolderList) const SizedBox(height: 10),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Listener(
                  onPointerDown: _startSmartQuoteHold,
                  onPointerMove: _moveSmartQuoteHold,
                  onPointerUp: (_) => _endSmartQuoteHold(),
                  onPointerCancel: (_) => _endSmartQuoteHold(cancelled: true),
                  child: Transform.scale(
                    scale: 1.12,
                    child: ClipOval(
                      child: FloatingActionButton(
                        heroTag: 'randomFeaturedNote',
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        foregroundColor: Theme.of(context).colorScheme.onPrimary,
                        shape: const CircleBorder(),
                        onPressed: notes.isEmpty && !_smartQuoteLongPressTriggered
                            ? null
                            : _handleRandomButtonTap,
                        tooltip: 'لمس: تصادفی · نگه‌داشتن ۲ ثانیه: مخفی/نمایش کارت',
                        child: const Icon(Icons.shuffle_rounded, size: 34),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Transform.scale(
                  scale: 1.12,
                  child: ClipOval(
                    child: FloatingActionButton(
                      heroTag: 'newNote',
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Theme.of(context).colorScheme.onPrimary,
                      shape: const CircleBorder(),
                      onPressed: () => edit(),
                      tooltip: 'یادداشت جدید',
                      child: const Icon(Icons.add_rounded, size: 38),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Transform.scale(
                  scale: 1.12,
                  child: ClipOval(
                    child: FloatingActionButton(
                      heroTag: 'folderList',
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Theme.of(context).colorScheme.onPrimary,
                      shape: const CircleBorder(),
                      onPressed: () => setState(() => _showFolderList = !_showFolderList),
                      tooltip: _showFolderList ? 'بستن فهرست پوشه‌ها' : 'نمایش پوشه‌ها',
                      child: Icon(
                        _showFolderList ? Icons.folder_open_rounded : Icons.folder_rounded,
                        size: 30,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Column(children: [
        if (isSearchExpanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              controller: search,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                hintText: 'جستجو در همه یادداشت‌ها',
                isDense: true,
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
            ),
          ),
        if(!loading && showSmartQuoteCard && !_smartQuoteCardHidden && featuredNote != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
            child: Builder(builder: (context) {
              const background = Color(0xFF17191C);
              const foreground = Color(0xFFE5E7EA);
              return Material(
                color: background,
                borderRadius: BorderRadius.circular(22),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => edit(note: featuredNote),
                  child: Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(minHeight: 88, maxHeight: 88),
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topRight,
                        end: Alignment.bottomLeft,
                        colors: [background, const Color(0xFF30343A)],
                      ),
                      border: Border.all(color: foreground.withValues(alpha: .12)),
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 2),
                        Text(
                          featuredNote!.title.trim().isEmpty ? 'بدون عنوان' : featuredNote!.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.start,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            height: 1.45,
                            color: foreground,
                            fontFamily: appInterfaceFontFamily.value,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          featuredText,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, height: 1.15, color: foreground.withValues(alpha: .82), fontFamily: appInterfaceFontFamily.value),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        Expanded(child:loading?const Center(child:CircularProgressIndicator()):items.isEmpty
          ? const SizedBox.shrink()
          :ListView.separated(padding:const EdgeInsets.fromLTRB(20,0,20,100),itemCount:items.length,separatorBuilder: (_, _) => const SizedBox(height: 10),itemBuilder:(_,i){
            final n=items[i];
            final backgroundColor = _backgroundColorFor(n);
            final query = search.text.trim();
            final matchingLines = query.isEmpty ? <String>[] : _matchingLines(n, query);
            final selected = _selectedNoteIds.contains(n.id);
            final plainNoteText = _notePlainText(n.body).trim();
            final firstNoteLine = plainNoteText.split(RegExp(r'[\r\n]')).first.trim();
            final menuVisible = _revealedNoteMenuId == n.id && !_selectionMode;
            return Card(
              elevation: selected ? 2 : 0,
              color: Colors.transparent,
              clipBehavior: Clip.antiAlias,
              child: Ink(
                decoration: BoxDecoration(
                  color: selected
                      ? Theme.of(context).colorScheme.primaryContainer
                      : n.backgroundImagePath == null ? Color(backgroundColor) : null,

                ),
                child: Stack(
                  fit: StackFit.passthrough,
                  children: [
                    if (n.backgroundImagePath != null && File(n.backgroundImagePath!).existsSync())
                      Positioned.fill(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: ImageFiltered(
                            imageFilter: ui.ImageFilter.blur(
                              sigmaX: noteCardBackgroundBlur * 0.24,
                              sigmaY: noteCardBackgroundBlur * 0.24,
                            ),
                            child: Opacity(
                              opacity: (noteCardBackgroundOpacity / 100).clamp(0.0, 1.0).toDouble(),
                              child: Image.file(
                                File(n.backgroundImagePath!),
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Listener(
                  onPointerDown: (_) {
                    if (!_selectionMode) _startNoteHold(n);
                  },
                  onPointerUp: (_) => _cancelNoteHold(),
                  onPointerCancel: (_) => _cancelNoteHold(),
                  child: InkWell(
                    onTap: () {
                      _cancelNoteHold();
                      // Consume the tap generated after a completed long press.
                      if (_noteHoldTriggered) {
                        _noteHoldTriggered = false;
                        return;
                      }
                      if (_selectionMode) {
                        _toggleNoteSelection(n);
                      } else {
                        setState(() => _revealedNoteMenuId = null);
                        edit(note: n, searchQuery: query.isEmpty ? null : query);
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (_selectionMode)
                                Checkbox(value: selected, onChanged: (_) => _toggleNoteSelection(n)),
                              if (pinnedNoteIds.contains(n.id))
                                const Padding(
                                  padding: EdgeInsets.only(left: 6),
                                  child: Icon(Icons.push_pin_rounded, size: 17),
                                ),
                              Expanded(
                                child: Text(
                                  n.title.isEmpty ? 'بدون عنوان' : n.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                    color: Color(n.themeTextColor),
                                    fontFamily: appInterfaceFontFamily.value,
                                  ),
                                ),
                              ),
                              if (menuVisible)
                                Builder(
                                  builder: (menuAnchorContext) => IconButton(
                                    tooltip: 'گزینه‌های یادداشت',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () {
                                      setState(() => _revealedNoteMenuId = null);
                                      showNoteMenu(n, anchorContext: menuAnchorContext);
                                    },
                                    icon: const Icon(Icons.more_vert),
                                  ),
                                ),
                            ],
                          ),
                          if (query.isNotEmpty && matchingLines.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: _searchHighlightedText(
                                matchingLines.first,
                                query,
                                textColor: Color(n.themeTextColor),
                                fontFamily: appInterfaceFontFamily.value,
                              ),
                            )
                          else if (query.isNotEmpty && n.title.toLowerCase().contains(query.toLowerCase()))
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: _searchHighlightedText(
                                'عنوان: ${n.title}',
                                query,
                                textColor: Color(n.themeTextColor),
                                fontFamily: appInterfaceFontFamily.value,
                              ),
                            )
                          else
                            Text(
                              firstNoteLine.isEmpty ? 'بدون متن' : firstNoteLine,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.25,
                                color: Color(n.themeTextColor),
                                fontFamily: appInterfaceFontFamily.value,
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Wrap(
                              spacing: 12,
                              runSpacing: 4,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.edit_calendar_outlined, size: 12, color: Color(n.themeTextColor).withValues(alpha: 0.72)),
                                    const SizedBox(width: 4),
                                    Text(
                                      'ویرایش: ${_formatNoteCardDate(n.updated)}',
                                      style: TextStyle(fontSize: 10, color: Color(n.themeTextColor).withValues(alpha: 0.78), fontFamily: appInterfaceFontFamily.value),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.text_fields_rounded, size: 12, color: Color(n.themeTextColor).withValues(alpha: 0.72)),
                                    const SizedBox(width: 4),
                                    Text(
                                      'کلمه: ${_toPersianDigits(_noteWordCount(n.body))}',
                                      style: TextStyle(fontSize: 10, color: Color(n.themeTextColor).withValues(alpha: 0.78), fontFamily: appInterfaceFontFamily.value),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.image_outlined, size: 12, color: Color(n.themeTextColor).withValues(alpha: 0.72)),
                                    const SizedBox(width: 4),
                                    Text(
                                      'عکس: ${_toPersianDigits(_noteImageCount(n))}',
                                      style: TextStyle(fontSize: 10, color: Color(n.themeTextColor).withValues(alpha: 0.78), fontFamily: appInterfaceFontFamily.value),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.auto_stories_outlined, size: 12, color: Color(n.themeTextColor).withValues(alpha: 0.72)),
                                    const SizedBox(width: 4),
                                    Text(
                                      'صفحات: ${_toPersianDigits(_notePageCount(n))}',
                                      style: TextStyle(fontSize: 10, color: Color(n.themeTextColor).withValues(alpha: 0.78), fontFamily: appInterfaceFontFamily.value),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (fullCardPreview && query.isEmpty) ...[
                            if (n.images.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: n.images.map<Widget>((path) => ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.file(
                                      File(path),
                                      width: 112,
                                      height: 112,
                                      fit: BoxFit.contain,
                                      errorBuilder: (context, error, stackTrace) => const SizedBox(
                                        width: 112,
                                        height: 112,
                                        child: Center(child: Icon(Icons.broken_image_outlined)),
                                      ),
                                    ),
                                  )).toList(),
                                ),
                              ),
                            if (n.audios.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    for (var audioIndex = 0; audioIndex < n.audios.length; audioIndex++)
                                      ActionChip(
                                        avatar: Icon(
                                          currentlyPlayingAudio == n.audios[audioIndex]
                                              ? Icons.volume_up_rounded
                                              : Icons.play_arrow_rounded,
                                          size: 18,
                                          color: Color(n.themeTextColor),
                                        ),
                                        label: Text(
                                          'پخش ویس ${audioIndex + 1}',
                                          style: TextStyle(
                                            color: Color(n.themeTextColor),
                                            fontFamily: appInterfaceFontFamily.value,
                                          ),
                                        ),
                                        onPressed: () => playNoteAudio(n.audios[audioIndex]),
                                        backgroundColor: Color(backgroundColor).withValues(alpha: .75),
                                      ),
                                  ],
                                ),
                              ),
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                date(n.updated),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Color(n.themeTextColor).withValues(alpha: .65),
                                  fontFamily: appInterfaceFontFamily.value,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                    ),
                  ],
                ),
              ),
            );
          })),
            ]),
          ],
        ),
      ),
    ));
  }
}

class FolderManagerDialog extends StatefulWidget {
  final List<NoteFolder> initialFolders;
  final Future<void> Function(List<NoteFolder>, Set<String>) onSave;
  final void Function(NoteFolder) onSelect;
  final Set<String> initialPinnedFolderIds;
  final Future<void> Function(NoteFolder) onTogglePin;
  const FolderManagerDialog({super.key, required this.initialFolders, required this.onSave, required this.onSelect, required this.initialPinnedFolderIds, required this.onTogglePin});
  @override
  State<FolderManagerDialog> createState() => _FolderManagerDialogState();
}

class _FolderManagerDialogState extends State<FolderManagerDialog> {
  late List<NoteFolder> folders;
  final Set<String> deletedIds = {};
  late final Set<String> pinnedFolderIds;
  final ScrollController _folderScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    folders = List.of(widget.initialFolders);
    pinnedFolderIds = Set<String>.of(widget.initialPinnedFolderIds);
  }

  @override
  void dispose() {
    _folderScrollController.dispose();
    super.dispose();
  }

  Future<String?> _askName({String title = 'نام پوشه', String initial = ''}) async {
    final controller = TextEditingController(text: initial);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(title),
          content: TextField(controller: controller, autofocus: true, maxLength: 30,
            decoration: const InputDecoration(hintText: 'نام پوشه')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('ذخیره')),
          ],
        ),
      ),
    );
    controller.dispose();
    if (value == null || value.trim().isEmpty) return null;
    return value.trim();
  }

  Future<void> _create() async {
    final name = await _askName(title: 'ایجاد پوشه');
    if (!mounted || name == null) return;
    final nameKey = _duplicateKey(name);
    if (folders.any((folder) => _duplicateKey(folder.name) == nameKey)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('این موضوع از قبل وجود دارد؛ نام دیگری انتخاب کن.')),
      );
      return;
    }
    setState(() => folders.add(NoteFolder(DateTime.now().microsecondsSinceEpoch.toString(), name)));
    await widget.onSave(folders, deletedIds);
  }

  Future<void> _rename(NoteFolder folder) async {
    final name = await _askName(title: 'تغییر نام پوشه', initial: folder.name);
    if (!mounted || name == null) return;
    final nameKey = _duplicateKey(name);
    if (folders.any((item) => item.id != folder.id && _duplicateKey(item.name) == nameKey)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('موضوعی با این نام از قبل وجود دارد؛ تغییر نام انجام نشد.')),
      );
      return;
    }
    setState(() {
      final index = folders.indexWhere((f) => f.id == folder.id);
      if (index >= 0) folders[index] = NoteFolder(folder.id, name);
    });
    await widget.onSave(folders, deletedIds);
  }

  Future<void> _delete(NoteFolder folder) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
        title: const Text('انتقال پوشه به سطل زباله'),
        content: Text('پوشه «${folder.name}» به همراه تمام یادداشت‌ها و تصاویرش به سطل زباله منتقل می‌شود و قابل بازیابی خواهد بود.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('انتقال به سطل زباله')),
        ],
      )),
    );
    if (confirmed != true) return;
    setState(() {
      folders.removeWhere((f) => f.id == folder.id);
      deletedIds.add(folder.id);
    });
    await widget.onSave(folders, deletedIds);
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('مدیریت پوشه‌ها'),
          leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
          actions: [IconButton(tooltip: 'ایجاد پوشه', onPressed: _create, icon: const Icon(Icons.create_new_folder_outlined))],
        ),
        body: folders.isEmpty
          ? const Center(child: Text('هنوز پوشه‌ای ایجاد نشده است.'))
          : Scrollbar(
              controller: _folderScrollController,
              thumbVisibility: folders.length > 5,
              interactive: true,
              child: ListView.separated(
                controller: _folderScrollController,
                primary: false,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: ClampingScrollPhysics(),
                ),
                padding: const EdgeInsets.fromLTRB(16, 16, 24, 96),
                itemCount: folders.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final folder = folders[index];
                return ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(folder.name),
                  onTap: () { widget.onSelect(folder); Navigator.pop(context); },
                  trailing: PopupMenuButton<String>(
                    onSelected: (value) {
                      if (value == 'pin') {
                        setState(() {
                          if (!pinnedFolderIds.add(folder.id)) pinnedFolderIds.remove(folder.id);
                        });
                        widget.onTogglePin(folder);
                      }
                      if (value == 'rename') _rename(folder);
                      if (value == 'delete') _delete(folder);
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'pin',
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(pinnedFolderIds.contains(folder.id) ? Icons.push_pin : Icons.push_pin_outlined),
                          title: Text(pinnedFolderIds.contains(folder.id) ? 'برداشتن سنجاق' : 'سنجاق کردن پوشه'),
                        ),
                      ),
                      const PopupMenuItem(value: 'rename', child: Text('تغییر نام')),
                      const PopupMenuItem(value: 'delete', child: Text('حذف پوشه')),
                    ],
                  ),
                );
                },
              ),
            ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _create,
          icon: const Icon(Icons.create_new_folder_outlined),
          label: const Text('پوشه جدید'),
        ),
      ),
    ),
  );
}

class _CompactNoteMenuItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isDestructive;

  const _CompactNoteMenuItem({
    required this.icon,
    required this.label,
    this.isDestructive = false,
  });

  @override
  Widget build(BuildContext context) => Row(
    textDirection: TextDirection.rtl,
    children: [
      Icon(icon, size: 18, color: isDestructive ? Colors.red : null),
      const SizedBox(width: 9),
      Flexible(
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            color: isDestructive ? Colors.red : null,
          ),
        ),
      ),
    ],
  );
}

class EditorPage extends StatefulWidget {
  final Note? note;
  final String? searchQuery;
  final Future<void> Function(Note note) onAutoSave;
  final Future<void> Function(String sourceNoteId, String targetNoteId) onAppendComplete;
  final Future<Note?> Function(Note note) onMoveNote;
  final Future<bool> Function(Note note) onDeleteNote;
  final void Function(Note note, Future<void> Function()? onSave, VoidCallback? onEdit, Future<Note?> Function(Note note)? onMove, Future<bool> Function(Note note)? onDelete, ValueChanged<NoteTheme>? onTheme, BuildContext anchorContext) onShowNoteMenu;
  final List<NoteTheme> themes;
  final List<String> customFonts;
  final List<String> previousTitles;
  final List<String> widgetCustomTitles;
  final List<Note> existingNotes;
  final NoteTheme initialTheme;
  final String? initialFolderId;
  final int? backgroundColorOverride;
  final String pageDisplayMode;
  final bool previousTitlePickerEnabled;
  final ValueChanged<double>? onBackgroundOpacityChanged;
  const EditorPage({super.key,this.note,this.searchQuery,required this.themes,required this.customFonts,required this.previousTitles,required this.widgetCustomTitles,required this.existingNotes,required this.initialTheme,required this.onAutoSave,required this.onAppendComplete,required this.onMoveNote,required this.onDeleteNote,required this.onShowNoteMenu, this.initialFolderId, this.backgroundColorOverride, this.pageDisplayMode = 'scroll', this.previousTitlePickerEnabled = true, this.onBackgroundOpacityChanged});
  @override
  State<EditorPage> createState()=>_EditorPageState();
}

class _EditorPageState extends State<EditorPage> with WidgetsBindingObserver {
  late final TextEditingController title;
  late final quill.QuillController controller;
  late final FocusNode _editorFocusNode;
  late final FocusNode _titleFocusNode;
  late final ScrollController _editorScrollController;
  late String draftId;
  Note? _activeNote;
  Timer? _autoSaveTimer;
  Timer? _saveMessageTimer;
  OverlayEntry? _saveMessageOverlay;
  final AudioRecorder recorder = AudioRecorder();
  final AudioPlayer audioPlayer = AudioPlayer();
  final List<String> audioPaths = [];
  bool isRecording = false;
  String? currentlyPlayingEditorAudio;
  List<int> _searchPositions = [];
  int _searchPositionIndex = 0;
  Note? _appendTarget;
  bool _showAdditionalToolbar = false;
  bool isEditing = false;
  bool _backSaveInProgress = false;
  DateTime? _lastPageTapAt;
  Offset? _lastPageTapPosition;
  Offset? _pagePointerDownPosition;
  bool _pagePointerMoved = false;
  double editorLineSpacing = 2.0;
  double editorPageMargin = 14.0;
  double editorBackgroundOpacity = 100.0;
  double editorBackgroundBlur = 0.0;
  static const List<String> defaultToolbarOrder = [
    'color', 'backgroundColor', 'listNumbers', 'pageMargin', 'alignRight',
    'alignCenter', 'alignLeft', 'theme', 'audio',
  ];
  late int themeColor, themeTextColor;
  late String themeFontFamily;
  String? folderId;
  String? backgroundImagePath;
  static const marker = '__quill_note_v1__';
  static const builtInToolbarFonts = ['sans-serif', 'Estedad'];
  Map<String, String> get toolbarFontFamilies => {
    for (final family in {...builtInToolbarFonts, ...widget.customFonts, themeFontFamily})
      'نمونه یک فونت · $family': family,
  };

  quill.Document _loadDocument(String? body, List<String> legacyImages) {
    if (body != null && body.startsWith(marker)) {
      try {
        final rawDelta = jsonDecode(body.substring(marker.length)) as List;
        const imageWidth = 1080.0;
        final normalizedDelta = rawDelta.map((rawOp) {
          final op = Map<String, dynamic>.from(rawOp as Map);
          final insert = op['insert'];
          if (insert is Map && insert['image'] is String) {
            final attributes = Map<String, dynamic>.from(
              (op['attributes'] as Map?) ?? const <String, dynamic>{},
            );
            // flutter_quill_extensions reads image sizing from the CSS-like
            // "style" attribute. A numeric "width" attribute is ignored.
            // Set width only so the source aspect ratio determines the height.
            attributes['style'] = 'width: ${imageWidth}px;';
            op['attributes'] = attributes;
          }
          return op;
        }).toList();
        return quill.Document.fromJson(normalizedDelta);
      } catch (_) {}
    }
    final old = _decodeNoteBlocks(body ?? '');
    final ops = <Map<String, dynamic>>[];
    for (final block in old) {
      if (block['type'] == 'image' && block['path'] is String) {
        ops.add({'insert': {'image': block['path']}});
        ops.add({'insert': '\n'});
      } else {
        final text = block['text'] as String? ?? '';
        if (text.isNotEmpty) ops.add({'insert': text});
        ops.add({'insert': '\n'});
      }
    }
    if (!(body?.startsWith('__rich_note_v1__') ?? false)) {
      for (final path in legacyImages) {
        ops.add({'insert': {'image': path}});
        ops.add({'insert': '\n'});
      }
    }
    if (ops.isEmpty) ops.add({'insert': '\n'});
    return quill.Document.fromJson(ops);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _activeNote = widget.note;
    draftId = _activeNote?.id ?? DateTime.now().microsecondsSinceEpoch.toString();
    isEditing = _activeNote == null;
    title = TextEditingController(text: _activeNote?.title ?? '');
    final doc = _loadDocument(_activeNote?.body, _activeNote?.images ?? const []);
    audioPlayer.onPlayerComplete.listen((_) { if (mounted) setState(() => currentlyPlayingEditorAudio = null); });
    controller = quill.QuillController(
      document: doc,
      selection: const TextSelection.collapsed(offset: 0),
    );
    controller.readOnly = !isEditing;
    // Keep editor focus and scrolling stable across autosave-driven rebuilds.
    // QuillEditor.basic creates its own FocusNode when none is supplied.
    _editorFocusNode = FocusNode();
    _titleFocusNode = FocusNode();
    _editorScrollController = ScrollController();
    _loadGlobalEditorSettings();
    if (_activeNote == null) {
      controller.formatSelection(quill.Attribute.fromKeyValue('size', '20'));
    }
    _rebuildSearchPositions();
    if (widget.searchQuery != null && widget.searchQuery!.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchPositions.isNotEmpty) _jumpToSearchPosition(0);
      });
    }
    title.addListener(_scheduleAutoSave);
    controller.addListener(_scheduleAutoSave);
    themeColor = widget.backgroundColorOverride ?? _activeNote?.themeColor ?? widget.initialTheme.backgroundColor;
    themeTextColor = _activeNote?.themeTextColor ?? widget.initialTheme.textColor;
    themeFontFamily = _activeNote?.themeFontFamily ?? widget.initialTheme.fontFamily;
    folderId = _activeNote?.folderId ?? widget.initialFolderId;
    backgroundImagePath = _activeNote?.backgroundImagePath;
    audioPaths.addAll(_activeNote?.audios ?? const []);
  }

  void _enableEditing({bool requestFocus = true}) {
    if (!mounted || isEditing) return;
    setState(() {
      isEditing = true;
      controller.readOnly = false;
    });
    if (requestFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && isEditing) _editorFocusNode.requestFocus();
      });
    }
  }

  void _handlePagePointerDown(PointerDownEvent event) {
    _pagePointerDownPosition = event.position;
    _pagePointerMoved = false;
  }

  void _handlePagePointerMove(PointerMoveEvent event) {
    final start = _pagePointerDownPosition;
    if (start != null && (event.position - start).distance > 12) {
      _pagePointerMoved = true;
    }
  }

  void _handlePagePointerUp(PointerUpEvent event) {
    final wasScrollOrDrag = _pagePointerMoved;
    _pagePointerDownPosition = null;
    _pagePointerMoved = false;
    if (wasScrollOrDrag) {
      _lastPageTapAt = null;
      _lastPageTapPosition = null;
      return;
    }
    if (_activeNote == null || isEditing) {
      _lastPageTapAt = null;
      _lastPageTapPosition = null;
      return;
    }
    final now = DateTime.now();
    final previousAt = _lastPageTapAt;
    final previousPosition = _lastPageTapPosition;
    if (previousAt != null &&
        previousPosition != null &&
        now.difference(previousAt) <= const Duration(milliseconds: 350) &&
        (event.position - previousPosition).distance <= 40) {
      _lastPageTapAt = null;
      _lastPageTapPosition = null;
      _enableEditing(requestFocus: true);
      return;
    }
    _lastPageTapAt = now;
    _lastPageTapPosition = event.position;
  }

  void _rebuildSearchPositions() {
    final query = widget.searchQuery?.trim() ?? '';
    _searchPositions = [];
    _searchPositionIndex = 0;
    if (query.isEmpty) return;
    final plain = controller.document.toPlainText();
    final lower = plain.toLowerCase();
    final target = query.toLowerCase();
    var offset = 0;
    while (offset <= lower.length - target.length) {
      final found = lower.indexOf(target, offset);
      if (found < 0) break;
      _searchPositions.add(found);
      offset = found + target.length;
    }
  }


  void _jumpToSearchPosition(int index) {
    if (_searchPositions.isEmpty || widget.searchQuery == null) return;
    final bounded = index.clamp(0, _searchPositions.length - 1).toInt();
    _searchPositionIndex = bounded;
    final start = _searchPositions[bounded];
    final end = (start + widget.searchQuery!.trim().length).clamp(start, controller.document.length - 1).toInt();
    controller.updateSelection(TextSelection(baseOffset: start, extentOffset: end), quill.ChangeSource.local);
    if (mounted) setState(() {});
  }


  void _moveSearchOccurrence(int delta) {
    if (_searchPositions.isEmpty) return;
    final next = (_searchPositionIndex + delta).clamp(0, _searchPositions.length - 1).toInt();
    _jumpToSearchPosition(next);
  }


  Future<void> selectEditorTheme() async {
    var opacity = editorBackgroundOpacity;
    var blur = editorBackgroundBlur;
    final selected = await showDialog<NoteTheme>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refreshDialog) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('انتخاب تم یادداشت'),
            content: SizedBox(
              width: double.maxFinite,
              height: MediaQuery.sizeOf(dialogContext).height * 0.62,
              child: ListView(
                shrinkWrap: true,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('شفافیت تصویر پس‌زمینه: ${opacity.round()}٪'),
                        Slider(
                          value: opacity, min: 0, max: 100, divisions: 100,
                          label: '${opacity.round()}٪',
                          onChanged: (value) {
                            refreshDialog(() => opacity = value);
                            if (mounted) {
                              setState(() {
                                editorBackgroundOpacity = value;
                                // Keep note-card background rendering in sync with
                                // the opacity currently applied inside the editor.
                                widget.onBackgroundOpacityChanged?.call(value);
                              });
                            }
                          },
                          onChangeEnd: (value) async {
                            await NotebookRepository().saveEditorBackgroundOpacity(value);
                          },
                        ),
                        const SizedBox(height: 4),
                        Text('میزان تاری تصویر: ${blur.round()}٪'),
                        Slider(
                          value: blur, min: 0, max: 100, divisions: 100,
                          label: '${blur.round()}٪',
                          onChanged: (value) {
                            refreshDialog(() => blur = value);
                            if (mounted) setState(() => editorBackgroundBlur = value);
                          },
                          onChangeEnd: (value) async {
                            await NotebookRepository().saveEditorBackgroundBlur(value);
                          },
                        ),
                        const Divider(height: 18),
                        const Text('تم‌های آماده', style: TextStyle(fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  ...widget.themes.map((theme) => ListTile(
                    leading: CircleAvatar(
                      backgroundColor: Color(theme.backgroundColor),
                      child: Icon(Icons.text_fields, color: Color(theme.textColor)),
                    ),
                    title: Text(theme.name),
                    selected: theme.backgroundColor == themeColor &&
                        theme.textColor == themeTextColor &&
                        theme.fontFamily == themeFontFamily,
                    onTap: () => Navigator.pop(dialogContext, theme),
                  )),
                ],
              ),
            ),
          actions: [
            TextButton.icon(
              onPressed: () {
                Navigator.pop(dialogContext);
                selectBackgroundImage();
              },
              icon: const Icon(Icons.image_outlined),
              label: const Text('انتخاب تصویر پس‌زمینه'),
            ),
            if (backgroundImagePath != null)
              TextButton.icon(
                onPressed: () {
                  Navigator.pop(dialogContext);
                  removeBackgroundImage();
                },
                icon: const Icon(Icons.hide_image_outlined),
                label: const Text('حذف تصویر پس‌زمینه'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('انصراف'),
            ),
          ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      themeColor = selected.backgroundColor;
      themeTextColor = selected.textColor;
      themeFontFamily = selected.fontFamily;
    });
  }

  // Copy gallery images into app storage so each note keeps a durable background.
  Future<void> selectBackgroundImage() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 92,
      );
      if (picked == null) return;
      final dir = await getApplicationDocumentsDirectory();
      final folder = Directory('${dir.path}/notebook_backgrounds');
      if (!await folder.exists()) await folder.create(recursive: true);
      final ext = picked.path.contains('.')
          ? picked.path.substring(picked.path.lastIndexOf('.'))
          : '.jpg';
      final savedPath = '${folder.path}/background_${DateTime.now().microsecondsSinceEpoch}$ext';
      await File(picked.path).copy(savedPath);
      if (!mounted) return;
      setState(() => backgroundImagePath = savedPath);
      _scheduleAutoSave();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('انتخاب تصویر پس‌زمینه ناموفق بود: $error')),
        );
      }
    }
  }

  void removeBackgroundImage() {
    setState(() => backgroundImagePath = null);
    _scheduleAutoSave();
  }

  Future<void> addImage() async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null) return;

      final documentsDirectory = await getApplicationDocumentsDirectory();
      final imageDirectory = Directory('${documentsDirectory.path}/notebook_images');
      if (!await imageDirectory.exists()) {
        await imageDirectory.create(recursive: true);
      }

      final extension = picked.path.contains('.')
          ? picked.path.substring(picked.path.lastIndexOf('.'))
          : '.jpg';
      final originalPath =
          '${imageDirectory.path}/${DateTime.now().microsecondsSinceEpoch}$extension';
      await File(picked.path).copy(originalPath);
      if (!mounted) return;

      final selectedPath = await Navigator.push<String>(
        context,
        MaterialPageRoute(
          builder: (_) => DrawingPage(imagePath: originalPath),
        ),
      );
      if (!mounted || selectedPath == null || selectedPath.isEmpty) return;

      final insertOffset = controller.selection.extentOffset
          .clamp(0, controller.document.length - 1)
          .toInt();
      final imageDelta = delta.Delta()
        ..retain(insertOffset)
        ..insert({'image': selectedPath})
        ..insert(String.fromCharCode(10));

      controller.document.compose(imageDelta, quill.ChangeSource.local);
      controller.updateSelection(
        TextSelection.collapsed(offset: insertOffset + 2),
        quill.ChangeSource.local,
      );
    } catch (error, stackTrace) {
      debugPrint('Adding note image failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('افزودن تصویر ناموفق بود: $error')),
        );
      }
    }
  }

  Future<void> _editEmbeddedImage(
    BuildContext imageContext,
    quill.EmbedContext embedContext,
  ) async {
    if (!isEditing) return;
    final imagePath = embedContext.node.value.data;
    if (imagePath is! String || imagePath.isEmpty) {
      if (mounted && imageContext.mounted) {
        ScaffoldMessenger.of(imageContext).showSnackBar(
          const SnackBar(content: Text('فایل تصویر برای ویرایش پیدا نشد.')),
        );
      }
      return;
    }

    final imageExists = await File(imagePath).exists();
    if (!mounted || !imageContext.mounted) return;
    if (!imageExists) {
      ScaffoldMessenger.of(imageContext).showSnackBar(
        const SnackBar(content: Text('فایل تصویر برای ویرایش پیدا نشد.')),
      );
      return;
    }

    final editedPath = await Navigator.push<String>(
      imageContext,
      MaterialPageRoute(builder: (_) => DrawingPage(imagePath: imagePath)),
    );
    if (!mounted || editedPath == null || editedPath == imagePath) return;

    // Replace exactly the tapped embed; the original file remains untouched.
    final replacement = delta.Delta()
      ..retain(embedContext.node.documentOffset)
      ..delete(1)
      ..insert({'image': editedPath});
    controller.document.compose(replacement, quill.ChangeSource.local);
  }

  void insertHorizontalRule() {
    final selection = controller.selection;
    final index = selection.start.clamp(0, controller.document.length - 1).toInt();
    final selectedLength = selection.end - selection.start;
    final change = delta.Delta()
      ..retain(index)
      ..delete(selectedLength)
      ..insert('\n')
      ..insert({'horizontalRule': true})
      ..insert('\n');
    controller.document.compose(change, quill.ChangeSource.local);
    controller.updateSelection(
      TextSelection.collapsed(offset: index + 3),
      quill.ChangeSource.local,
    );
  }

  Future<void> toggleRecording() async {
    if(isRecording){
      final path=await recorder.stop();
      if(path!=null&&mounted){setState(()=>audioPaths.add(path));_scheduleAutoSave();}
      if(mounted)setState(()=>isRecording=false);
      return;
    }
    if(!await recorder.hasPermission()){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('برای ضبط صدا، اجازه دسترسی به میکروفون را فعال کن.')));
      return;
    }
    final dir=await getApplicationDocumentsDirectory();
    final folder = Directory('${dir.path}/notebook_audio');
    if(!await folder.exists())await folder.create(recursive:true);
    final path = '${folder.path}/voice_${DateTime.now().microsecondsSinceEpoch}.m4a';
    await recorder.start(const RecordConfig(encoder:AudioEncoder.aacLc),path:path);
    if(mounted)setState(()=>isRecording=true);
  }

  Future<void> playAudio(String path) async {
    try {
      if (!await File(path).exists()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('فایل ویس پیدا نشد.')),
          );
        }
        return;
      }
      if (currentlyPlayingEditorAudio == path && audioPlayer.state == PlayerState.playing) {
        await audioPlayer.pause();
        if (mounted) setState(() => currentlyPlayingEditorAudio = null);
        return;
      }
      await audioPlayer.stop();
      if (!mounted) return;
      setState(() => currentlyPlayingEditorAudio = path);
      await audioPlayer.play(DeviceFileSource(path), mode: PlayerMode.mediaPlayer);
    } catch (error) {
      if (mounted) {
        setState(() => currentlyPlayingEditorAudio = null);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('پخش ویس ناموفق بود: $error')),
        );
      }
    }
  }

  Future<void> setNumericFontSize() async {
    final input=TextEditingController(text:'20');
    final value=await showDialog<double>(context:context,builder:(ctx)=>Directionality(textDirection:TextDirection.rtl,child:AlertDialog(
      title:const Text('اندازه متن'),
      content:TextField(controller:input,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'اندازه بر حسب پوینت',hintText:'مثلاً 20')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('انصراف')),FilledButton(onPressed:(){final n=double.tryParse(input.text.trim());if(n!=null&&n>=6&&n<=42)Navigator.pop(ctx,n);},child:const Text('اعمال'))],
    )));
    input.dispose();
    if(value!=null){controller.formatSelection(quill.Attribute.fromKeyValue('size',value.toString()));}
  }

  Future<void> _applyPreviousTitle(String selectedTitle) async {
    if (!mounted || !widget.previousTitlePickerEnabled) return;
    final selectedTitleKey = _duplicateKey(selectedTitle);
    final matchingNotes = widget.existingNotes
        .where((note) => _duplicateKey(note.title) == selectedTitleKey)
        .toList();
    if (matchingNotes.length > 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('چند یادداشت با این عنوان وجود دارد؛ برای جلوگیری از تغییر یادداشت اشتباه، ذخیره انجام نشد.')),
      );
      return;
    }
    if (matchingNotes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('یادداشت انتخاب‌شده پیدا نشد. فهرست را به‌روزرسانی کن و دوباره تلاش کن.')),
      );
      return;
    }
    if (_activeNote?.id == matchingNotes.single.id) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('این یادداشت همین حالا باز است؛ برای جلوگیری از تکرار، عنوان دیگری انتخاب کن.')),
      );
      return;
    }
    final target = matchingNotes.single;
    setState(() {
      _appendTarget = target;
      folderId = target.folderId;
      themeColor = target.themeColor;
      themeTextColor = target.themeTextColor;
      themeFontFamily = target.themeFontFamily;
      backgroundImagePath = target.backgroundImagePath;
    });
    title.value = TextEditingValue(
      text: selectedTitle,
      selection: TextSelection.collapsed(offset: selectedTitle.length),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('متن جدید در انتهای یادداشت «$selectedTitle» ذخیره می‌شود.')),
    );
  }

  Note? _buildNote() {
    final delta = controller.document.toDelta().toJson();
    final plain = controller.document.toPlainText().trim();
    final hasContent = delta.any((op) => op['insert'] is Map);
    if (_appendTarget != null) {
      // Do not alter the selected note merely because its title was selected.
      // A real text, image, or audio addition is required before saving.
      if (plain.isEmpty && !hasContent && audioPaths.isEmpty) return null;

      final target = _appendTarget!;
      final oldDocument = _loadDocument(target.body, target.images);
      final mergedDelta = oldDocument.toDelta().toJson()
          .map((op) => Map<String, dynamic>.from(op))
          .toList();
      final appendedDelta = delta
          .map((op) => Map<String, dynamic>.from(op))
          .toList();

      // Remove only Quill's final document newline. Horizontal rules inside
      // the body remain ordinary content and are never treated as append points.
      void removeTerminalNewline(List<Map<String, dynamic>> operations) {
        if (operations.isEmpty) return;
        final lastInsert = operations.last['insert'];
        if (lastInsert is String && lastInsert.endsWith('\n')) {
          final shortened = lastInsert.substring(0, lastInsert.length - 1);
          if (shortened.isEmpty) {
            operations.removeLast();
          } else {
            operations.last['insert'] = shortened;
          }
        }
      }

      // This returns true only when the LAST meaningful operation is our
      // horizontal-rule embed. Any rule earlier in the note is ignored.
      bool endsWithAppendSeparator(List<Map<String, dynamic>> operations) {
        for (var i = operations.length - 1; i >= 0; i--) {
          final insert = operations[i]['insert'];
          if (insert is String) {
            if (insert.replaceAll('\n', '').isEmpty) continue;
            return false;
          }
          if (insert is Map && insert['horizontalRule'] == true) {
            return true;
          }
          return false;
        }
        return false;
      }

      removeTerminalNewline(mergedDelta);
      removeTerminalNewline(appendedDelta);

      // Add a separator before the appended text only if the existing note
      // does not already END with a separator. Internal rules do not qualify.
      if (!endsWithAppendSeparator(mergedDelta)) {
        mergedDelta.add({'insert': '\n'});
        mergedDelta.add({'insert': {'horizontalRule': true}});
        mergedDelta.add({'insert': '\n'});
      }

      mergedDelta.addAll(appendedDelta);

      // Finish this appended entry with one separator, unless its own final
      // meaningful operation is already a horizontal-rule embed.
      if (!endsWithAppendSeparator(mergedDelta)) {
        mergedDelta.add({'insert': '\n'});
        mergedDelta.add({'insert': {'horizontalRule': true}});
      }
      mergedDelta.add({'insert': '\n'});

      final newImagePaths = <String>[];
      for (final op in delta) {
        if (op['insert'] is Map) {
          final image = (op['insert'] as Map)['image'];
          if (image is String && !image.startsWith('http')) newImagePaths.add(image);
        }
      }
      final allImages = <String>{...target.images, ...newImagePaths}.toList();
      final allAudios = <String>{...target.audios, ...audioPaths}.toList();
      return Note(
        target.id,
        target.title,
        marker + jsonEncode(mergedDelta),
        DateTime.now(),
        allImages,
        themeColor,
        themeTextColor,
        themeFontFamily,
        folderId,
        allAudios,
        backgroundImagePath,
      );
    }

    if (_activeNote == null && title.text.trim().isEmpty && plain.isEmpty && !hasContent && audioPaths.isEmpty && backgroundImagePath == null) return null;
    final imagePaths = <String>[];
    for (final op in delta) {
      if (op['insert'] is Map) {
        final image = (op['insert'] as Map)['image'];
        if (image is String && !image.startsWith('http')) imagePaths.add(image);
      }
    }
    return Note(
      draftId, title.text.trim(), marker + jsonEncode(delta), DateTime.now(), imagePaths,
      themeColor, themeTextColor, themeFontFamily, folderId, List.of(audioPaths), backgroundImagePath,
    );
  }

  Future<void> _loadGlobalEditorSettings() async {
    final repository = NotebookRepository();
    final values = await Future.wait<double>([
      repository.loadEditorLineSpacing(),
      repository.loadEditorPageMargin(),
      repository.loadEditorBackgroundOpacity(),
      repository.loadEditorBackgroundBlur(),
    ]);
    if (!mounted) return;
    setState(() {
      editorLineSpacing = values[0].clamp(0.8, 3.0).toDouble();
      editorPageMargin = values[1].clamp(0.0, 48.0).toDouble();
      editorBackgroundOpacity = values[2].clamp(0.0, 100.0).toDouble();
      editorBackgroundBlur = values[3].clamp(0.0, 100.0).toDouble();
    });
    _applyGlobalLineSpacing();
  }

  void _applyGlobalLineSpacing() {
    final documentLength = controller.document.length;
    if (documentLength <= 1) return;
    controller.formatText(
      0,
      documentLength,
      quill.Attribute.fromKeyValue('line-height', editorLineSpacing),
    );
  }

  Future<void> _showLineSpacingSettings() async {
    var value = editorLineSpacing;
    final selected = await showDialog<double>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refreshDialog) => AlertDialog(
          title: const Text('فاصله بین خطوط'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('ضریب فاصله: ${value.toStringAsFixed(2)}'),
              Slider(
                value: value,
                min: 0.8,
                max: 3.0,
                divisions: 22,
                label: value.toStringAsFixed(2),
                onChanged: (next) => refreshDialog(() => value = next),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, value), child: const Text('اعمال')),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() => editorLineSpacing = selected);
    _applyGlobalLineSpacing();
    await NotebookRepository().saveEditorLineSpacing(selected);
    _scheduleAutoSave();
  }

  Future<void> _showPageMarginSettings() async {
    var value = editorPageMargin;
    final selected = await showDialog<double>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refreshDialog) => AlertDialog(
          title: const Text('فاصله متن از حاشیه صفحه'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('فاصله از هر طرف: ${value.round()} پیکسل'),
              Slider(
                value: value,
                min: 0,
                max: 48,
                divisions: 24,
                label: '${value.round()}',
                onChanged: (next) => refreshDialog(() => value = next),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, value), child: const Text('اعمال')),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() => editorPageMargin = selected);
    await NotebookRepository().saveEditorPageMargin(selected);
  }

  Widget _toolbarButtonSurface(Widget child) {
    // Every toolbar action is anchored to the same fixed 48x48 hit area.
    // The parent row may resize, but the button surface and its icon never
    // inherit that changing width or alignment.
    return SizedBox(
      width: 48,
      height: 48,
      child: Center(
        child: SizedBox(
          width: 48,
          height: 48,
          child: Material(
            color: Color(themeColor),
            child: ClipRect(
              child: Center(
                child: ScrollConfiguration(
                  behavior: const _NoDragToolbarScrollBehavior(),
                  child: IconTheme.merge(
                    data: const IconThemeData(color: Colors.black, size: 24),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildToolbarControl(String tool) {
    // Keep Quill's own color-picker implementation (including its full
    // palette and selection-formatting behavior), but mount it directly in
    // our fixed 48x48 slot instead of embedding a whole QuillSimpleToolbar.
    if (tool == 'color' || tool == 'backgroundColor') {
      return _toolbarButtonSurface(
        quill.QuillToolbarColorButton(
          controller: controller,
          isBackground: tool == 'backgroundColor',
          options: quill.QuillToolbarColorButtonOptions(
            iconData: tool == 'color'
                ? Icons.format_color_text_rounded
                : Icons.format_color_fill_rounded,
            tooltip: tool == 'color' ? 'رنگ متن' : 'رنگ پس‌زمینه متن',
          ),
        ),
      );
    }

    // Alignment actions use plain fixed-size IconButtons. The formatting
    // attributes and selected-text behavior remain the same as before.
    final alignmentButtons = <String, Widget>{
      'alignRight': IconButton(
        tooltip: 'راست‌چین',
        onPressed: () => controller.formatSelection(
          quill.Attribute.fromKeyValue('align', 'right'),
        ),
        icon: const Icon(Icons.format_align_right_rounded, color: Colors.black),
      ),
      'alignCenter': IconButton(
        tooltip: 'وسط‌چین',
        onPressed: () => controller.formatSelection(
          quill.Attribute.fromKeyValue('align', 'center'),
        ),
        icon: const Icon(Icons.format_align_center_rounded, color: Colors.black),
      ),
      'alignLeft': IconButton(
        tooltip: 'چپ‌چین',
        onPressed: () => controller.formatSelection(
          quill.Attribute.fromKeyValue('align', 'left'),
        ),
        icon: const Icon(Icons.format_align_left_rounded, color: Colors.black),
      ),
    };
    if (alignmentButtons.containsKey(tool)) {
      return _toolbarButtonSurface(alignmentButtons[tool]!);
    }

    // These controls must not be hosted by QuillSimpleToolbar: its internal
    // layout was allowing their icons to drift inside the surrounding slot.
    if (tool == 'theme') {
      return _toolbarButtonSurface(
        IconButton(
          tooltip: 'انتخاب تم',
          onPressed: selectEditorTheme,
          icon: const Icon(Icons.palette_rounded, color: Colors.black),
        ),
      );
    }
    if (tool == 'pageMargin') {
      return _toolbarButtonSurface(
        IconButton(
          tooltip: 'فاصله از حاشیه صفحه',
          onPressed: _showPageMarginSettings,
          icon: const Icon(Icons.padding_rounded, color: Colors.black),
        ),
      );
    }
    if (tool == 'listNumbers') {
      return _toolbarButtonSurface(
        quill.QuillToolbarToggleStyleButton(
          controller: controller,
          attribute: quill.Attribute.ol,
          options: const quill.QuillToolbarToggleStyleButtonOptions(
            iconData: Icons.format_list_numbered_rounded,
            tooltip: 'فهرست شماره‌دار',
            iconSize: 24,
            iconButtonFactor: 1,
          ),
        ),
      );
    }

    final customOptions = <String, quill.QuillToolbarCustomButtonOptions>{
      'pageMargin': quill.QuillToolbarCustomButtonOptions(
        icon: const Icon(Icons.padding_rounded, color: Colors.black),
        tooltip: 'فاصله از حاشیه صفحه',
        onPressed: _showPageMarginSettings,
      ),
      'horizontalRule': quill.QuillToolbarCustomButtonOptions(
        icon: const Icon(Icons.horizontal_rule_rounded, color: Colors.black),
        tooltip: 'درج خط افقی',
        onPressed: insertHorizontalRule,
      ),
      'theme': quill.QuillToolbarCustomButtonOptions(
        icon: const Icon(Icons.palette_rounded, color: Colors.black),
        tooltip: 'انتخاب تم',
        onPressed: selectEditorTheme,
      ),
      'audio': quill.QuillToolbarCustomButtonOptions(
        icon: Icon(isRecording ? Icons.stop_circle_rounded : Icons.mic_rounded, color: Colors.black),
        tooltip: isRecording ? 'پایان ضبط ویس' : 'اضافه کردن ویس',
        onPressed: toggleRecording,
      ),
    };
    final custom = customOptions[tool];
    return _toolbarButtonSurface(
      quill.QuillSimpleToolbar(
        controller: controller,
        config: quill.QuillSimpleToolbarConfig(
          multiRowsDisplay: false,
          embedButtons: const [],
          customButtons: custom == null ? const [] : [custom],
          showDividers: false,
          showFontFamily: false,
          showFontSize: false,
          showBoldButton: false,
          showItalicButton: false,
          showSmallButton: false,
          showUnderLineButton: false,
          showLineHeightButton: false,
          showStrikeThrough: false,
          showInlineCode: false,
          showColorButton: false,
          showBackgroundColorButton: false,
          showClearFormat: false,
          showAlignmentButtons: false,
          showLeftAlignment: false,
          showCenterAlignment: false,
          showRightAlignment: false,
          showJustifyAlignment: false,
          showHeaderStyle: false,
          showListNumbers: false,
          showListBullets: false,
          showListCheck: false,
          showCodeBlock: false,
          showQuote: false,
          showIndent: false,
          showLink: false,
          showUndo: false,
          showRedo: false,
          showDirection: false,
          showSearchButton: false,
          showSubscript: false,
          showSuperscript: false,
          // Quill renders its own toolbar surface; set its background explicitly
          // so it cannot cover the theme-colored surface behind this control.
          color: Color(themeColor),
          decoration: BoxDecoration(color: Color(themeColor)),
        ),
      ),
    );
  }

  Widget _buildFontSizeButton() {
    return _toolbarButtonSurface(
      PopupMenuButton<String>(
        tooltip: 'اندازه فونت',
        color: Color(themeColor),
        icon: const Icon(Icons.format_size_rounded, color: Colors.black),
        onSelected: (size) {
          controller.formatSelection(quill.Attribute.fromKeyValue('size', size));
        },
        itemBuilder: (context) => [
          for (var size = 6; size <= 42; size++)
            PopupMenuItem<String>(value: '$size', child: Text('$size')),
        ],
      ),
    );
  }

  Widget _buildFontFamilyButton() {
    final families = toolbarFontFamilies.entries.toList();
    return _toolbarButtonSurface(
      PopupMenuButton<String>(
        tooltip: 'نوع فونت',
        color: Color(themeColor),
        icon: const Icon(Icons.font_download_rounded, color: Colors.black),
        onSelected: (family) {
          controller.formatSelection(quill.Attribute.fromKeyValue('font', family));
        },
        itemBuilder: (context) => [
          for (final family in families)
            PopupMenuItem<String>(value: family.value, child: Text(family.key)),
        ],
      ),
    );
  }

  Widget _buildLineSpacingButton() {
    return _toolbarButtonSurface(
      IconButton(
        tooltip: 'ارتفاع خطوط',
        onPressed: _showLineSpacingSettings,
        icon: const Icon(Icons.format_line_spacing_rounded, color: Colors.black),
      ),
    );
  }

  Widget _buildEditorToolbar() {
    // Both toolbar rows use the note's background theme.
    final toolbarBackground = Color(themeColor);
    final buttonStyle = ButtonStyle(
      alignment: Alignment.center,
      backgroundColor: WidgetStatePropertyAll(toolbarBackground),
      foregroundColor: Color(themeTextColor) == Colors.transparent
          ? const WidgetStatePropertyAll(Colors.black)
          : WidgetStatePropertyAll(Color(themeTextColor)),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
      maximumSize: const WidgetStatePropertyAll(Size(48, 48)),
      fixedSize: const WidgetStatePropertyAll(Size(48, 48)),
      padding: const WidgetStatePropertyAll(EdgeInsets.zero),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      splashFactory: NoSplash.splashFactory,
      animationDuration: Duration.zero,
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
    final toolbarTheme = Theme.of(context).copyWith(
      iconTheme: IconThemeData(color: Color(themeTextColor)),
      iconButtonTheme: IconButtonThemeData(style: buttonStyle),
      popupMenuTheme: PopupMenuThemeData(color: toolbarBackground),
    );

    // The expanded tools use a wrapping layout instead of a horizontal
    // ListView. This removes drag/scroll hit-test boundaries between controls
    // and keeps every revealed tool visible above the fixed primary strip.
    Widget expandedToolsPanel(List<Widget> controls) {
      return SizedBox(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Wrap(
              alignment: WrapAlignment.spaceEvenly,
              runAlignment: WrapAlignment.center,
              spacing: 0,
              runSpacing: 0,
              children: controls,
            ),
          ),
        ),
      );
    }

    // Use plain IconButtons in the primary strip instead of nesting
    // QuillSimpleToolbar. Quill's internal layout can impose its own button
    // constraints and cause apparent icon drift inside otherwise fixed slots.
    // The parent Row gives each of these six controls one equal-width slot.
    // Undo, redo, and image insertion are implemented directly in this fixed primary strip.
    final primaryControls = <Widget>[
      IconButton(
        tooltip: 'درج خط افقی',
        onPressed: insertHorizontalRule,
        icon: const Icon(Icons.horizontal_rule_rounded, color: Colors.black),
      ),
      IconButton(
        tooltip: 'بازگشت',
        onPressed: controller.undo,
        icon: const Icon(Icons.undo_rounded, color: Colors.black),
      ),
      IconButton(
        tooltip: 'انجام دوباره',
        onPressed: controller.redo,
        icon: const Icon(Icons.redo_rounded, color: Colors.black),
      ),
      IconButton(
        tooltip: 'افزودن تصویر',
        onPressed: addImage,
        icon: const Icon(Icons.add_photo_alternate_rounded, color: Colors.black),
      ),
      IconButton(
        tooltip: 'ذخیره یادداشت',
        onPressed: isEditing ? () => save(closeAfterSave: true) : null,
        icon: const Icon(Icons.save_outlined, color: Colors.black),
      ),
      IconButton(
        tooltip: _showAdditionalToolbar ? 'بستن ابزارهای بیشتر' : 'ابزارهای بیشتر',
        onPressed: () => setState(
          () => _showAdditionalToolbar = !_showAdditionalToolbar,
        ),
        icon: Icon(
          _showAdditionalToolbar
              ? Icons.keyboard_arrow_down_rounded
              : Icons.keyboard_arrow_up_rounded,
          color: Colors.black,
        ),
      ),
    ];

    // Keep all existing secondary editor tools available in a dedicated row.
    // This row remains open after a tool is selected and closes only when the
    // fifth primary control is tapped again.
    final additionalControls = <Widget>[
      _buildLineSpacingButton(),
      _buildFontSizeButton(),
      _buildFontFamilyButton(),
      for (final tool in defaultToolbarOrder) _buildToolbarControl(tool),
    ];

    return Theme(
      data: toolbarTheme,
      child: Material(
        color: toolbarBackground,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_showAdditionalToolbar)
              expandedToolsPanel(additionalControls),
            // The six primary actions always occupy equal-width slots across the
            // available screen width; this strip stays directly above the IME.
            SizedBox(
              height: 52,
              width: double.infinity,
              child: Row(
                textDirection: TextDirection.rtl,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final control in primaryControls)
                    Expanded(
                      child: SizedBox.expand(
                        child: Center(child: control),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? _duplicateDraftError(Note draft) {
    final excludedIds = <String>{
      if (_activeNote != null) _activeNote!.id,
      if (_appendTarget != null) _appendTarget!.id,
    };
    final candidates = widget.existingNotes
        .where((existing) => !excludedIds.contains(existing.id))
        .toList();

    final titleKey = _duplicateKey(draft.title);
    final originalTitleKey = _duplicateKey(_activeNote?.title ?? '');
    final titleChanged = _activeNote == null ||
        _appendTarget != null ||
        titleKey != originalTitleKey;
    final matchesWidgetCustomTitle = widget.widgetCustomTitles.any((existingTitle) =>
        _duplicateKey(existingTitle) == titleKey &&
        (_appendTarget == null ||
            _duplicateKey(existingTitle) != _duplicateKey(_appendTarget!.title)));
    if (titleChanged && titleKey.isNotEmpty &&
        (matchesWidgetCustomTitle ||
            candidates.any((existing) => _duplicateKey(existing.title) == titleKey))) {
      return 'عنوان «${draft.title}» از قبل وجود دارد؛ عنوان دیگری انتخاب کن.';
    }

    final draftTextKey = _duplicateKey(_notePlainText(draft.body));
    final originalTextKey = _duplicateKey(
      _activeNote == null ? '' : _notePlainText(_activeNote!.body),
    );
    final contentChanged = _activeNote == null ||
        _appendTarget != null ||
        draftTextKey != originalTextKey;
    if (contentChanged && draftTextKey.isNotEmpty &&
        candidates.any((existing) =>
            _noteContainsExactText(existing.body, draftTextKey))) {
      return 'این نوشته قبلاً ثبت شده است؛ متن تکراری ذخیره نمی‌شود.';
    }

    if (_appendTarget != null) {
      final appendedTextKey = _duplicateKey(controller.document.toPlainText());
      if (appendedTextKey.isNotEmpty) {
        final duplicatesAnotherNote = candidates.any((existing) =>
            _noteContainsExactText(existing.body, appendedTextKey));
        final duplicatesDestination = _noteContainsExactText(
          _appendTarget!.body,
          appendedTextKey,
        );
        if (duplicatesAnotherNote || duplicatesDestination) {
          return 'متنی که می‌خواهی منتقل کنی قبلاً در دفترچه ثبت شده است؛ انتقال انجام نشد.';
        }
      }
    }
    return null;
  }

  void _scheduleAutoSave() {
    if (!isEditing) return;
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(milliseconds: 500), _persistDraft);
  }

  Future<void> _persistDraft() async {
    if (!isEditing) return;
    _autoSaveTimer?.cancel();
    final draft = _buildNote();
    if (draft == null || _duplicateDraftError(draft) != null) return;
    await widget.onAutoSave(draft);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _persistDraft();
    }
  }

  void _removeSaveMessage() {
    _saveMessageTimer?.cancel();
    _saveMessageTimer = null;
    final entry = _saveMessageOverlay;
    _saveMessageOverlay = null;
    if (entry != null) {
      entry.remove();
      entry.dispose();
    }
  }

  void _showSavedMessage() {
    _removeSaveMessage();
    final overlay = Overlay.of(context);
    final entry = OverlayEntry(
      builder: (_) => Positioned.fill(
        child: IgnorePointer(
          child: Material(
            color: Colors.transparent,
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xE6202020),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                  child: Text(
                    'یادداشت ذخیره شد',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _saveMessageOverlay = entry;
    overlay.insert(entry);
    _saveMessageTimer = Timer(
      const Duration(milliseconds: 500),
      _removeSaveMessage,
    );
  }

  Future<void> _saveOnFirstBack() async {
    if (_backSaveInProgress) return;
    _backSaveInProgress = true;
    try {
      await save();
    } finally {
      if (mounted) _backSaveInProgress = false;
    }
  }

  Future<void> save({bool closeAfterSave = false}) async {
    _autoSaveTimer?.cancel();
    final note = _buildNote();
    if (note == null) {
      if (closeAfterSave) {
        Navigator.pop(context);
      } else if (mounted) {
        setState(() {
          isEditing = false;
          controller.readOnly = true;
        });
        FocusScope.of(context).unfocus();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('یادداشت خالی است؛ چیزی برای ذخیره وجود ندارد.'),
            duration: Duration(milliseconds: 500),
          ),
        );
      }
      return;
    }
    final duplicateError = _duplicateDraftError(note);
    if (duplicateError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(duplicateError)),
      );
      return;
    }
    await widget.onAutoSave(note);
    final sourceNote = _activeNote;
    final appendTarget = _appendTarget;
    if (sourceNote != null && appendTarget != null && sourceNote.id != appendTarget.id) {
      // Complete the move only after the destination has been persisted.
      // Autosave intentionally keeps the source until the user confirms Save.
      await widget.onAppendComplete(sourceNote.id, appendTarget.id);
    }
    if (!mounted) return;
    setState(() {
      _activeNote = note;
      draftId = note.id;
      _appendTarget = null;
      isEditing = false;
      controller.readOnly = true;
      themeColor = note.themeColor;
      themeTextColor = note.themeTextColor;
      themeFontFamily = note.themeFontFamily;
      folderId = note.folderId;
      backgroundImagePath = note.backgroundImagePath;
      _showAdditionalToolbar = false;
    });
    title.value = TextEditingValue(
      text: note.title,
      selection: TextSelection.collapsed(offset: note.title.length),
    );
    controller.document = _loadDocument(note.body, note.images);
    controller.updateSelection(
      const TextSelection.collapsed(offset: 0),
      quill.ChangeSource.local,
    );
    audioPaths
      ..clear()
      ..addAll(note.audios);
    _autoSaveTimer?.cancel();
    FocusScope.of(context).unfocus();
    if (!closeAfterSave) _showSavedMessage();
    if (closeAfterSave && mounted) {
      Navigator.of(context).pop(note);
    }
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    _saveMessageTimer?.cancel();
    final saveOverlay = _saveMessageOverlay;
    _saveMessageOverlay = null;
    if (saveOverlay != null) {
      saveOverlay.remove();
      saveOverlay.dispose();
    }
    _persistDraft();
    WidgetsBinding.instance.removeObserver(this);
    title.removeListener(_scheduleAutoSave);
    controller.removeListener(_scheduleAutoSave);
    title.dispose();
    _editorFocusNode.dispose();
    _titleFocusNode.dispose();
    _editorScrollController.dispose();
    recorder.dispose();
    audioPlayer.dispose();
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: false,
    onPopInvokedWithResult: (didPop, result) {
      if (didPop) return;
      if (isEditing) {
        _saveOnFirstBack();
      } else {
        Navigator.of(context).pop(_activeNote);
      }
    },
    child: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(actions: [
        Builder(
          builder: (menuAnchorContext) => IconButton(
            tooltip: 'گزینه‌های یادداشت',
            icon: const Icon(Icons.more_vert),
            onPressed: () {
              final draft = _buildNote();
              if (draft != null) {
                final navigator = Navigator.of(menuAnchorContext);
                widget.onShowNoteMenu(
                  draft,
                  isEditing ? () => save(closeAfterSave: true) : null,
                  isEditing ? null : _enableEditing,
                  (draft) async {
                    final moved = await widget.onMoveNote(draft);
                    if (moved != null && mounted && navigator.mounted) {
                      setState(() => folderId = moved.folderId);
                      navigator.pop(moved);
                    }
                    return moved;
                  },
                  (draft) async {
                    final deleted = await widget.onDeleteNote(draft);
                    if (!mounted || !navigator.mounted) return deleted;
                    if (deleted) {
                      _autoSaveTimer?.cancel();
                      setState(() {
                        isEditing = false;
                        controller.readOnly = true;
                      });
                      navigator.pop();
                    }
                    return deleted;
                  },
                  (theme) {
                    if (!mounted) return;
                    setState(() {
                      themeColor = theme.backgroundColor;
                      themeTextColor = theme.textColor;
                      themeFontFamily = theme.fontFamily;
                    });
                    _scheduleAutoSave();
                  },
                  menuAnchorContext,
                );
              }
            },
          ),
        ),
        if (widget.searchQuery != null && _searchPositions.isNotEmpty) ...[
          IconButton(tooltip: 'نتیجه قبلی', onPressed: _searchPositionIndex > 0 ? () => _moveSearchOccurrence(-1) : null, icon: const Icon(Icons.keyboard_arrow_up)),
          Center(child: Text('${_searchPositionIndex + 1} / ${_searchPositions.length}')),
          IconButton(tooltip: 'نتیجه بعدی', onPressed: _searchPositionIndex < _searchPositions.length - 1 ? () => _moveSearchOccurrence(1) : null, icon: const Icon(Icons.keyboard_arrow_down)),
        ],
      ]),
      backgroundColor: Colors.transparent,
      body: Column(children: [
        Expanded(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: _handlePagePointerDown,
            onPointerMove: _handlePagePointerMove,
            onPointerUp: _handlePagePointerUp,
            onPointerCancel: (_) {
              _pagePointerDownPosition = null;
              _pagePointerMoved = false;
              _lastPageTapAt = null;
              _lastPageTapPosition = null;
            },
            child: Container(
            color: Color(themeColor),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (backgroundImagePath != null && File(backgroundImagePath!).existsSync())
                  Positioned.fill(
                    child: ClipRect(
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: editorBackgroundBlur * 0.24,
                          sigmaY: editorBackgroundBlur * 0.24,
                        ),
                        child: Opacity(
                          opacity: (editorBackgroundOpacity / 100).clamp(0.0, 1.0).toDouble(),
                          child: ColorFiltered(
                            colorFilter: ColorFilter.mode(
                              Colors.black.withValues(alpha: 0.12),
                              BlendMode.darken,
                            ),
                            child: Image.file(
                              File(backgroundImagePath!),
                              fit: BoxFit.cover,
                              width: double.infinity,
                              height: double.infinity,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Column(children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RawAutocomplete<String>(
                  textEditingController: title,
                  focusNode: _titleFocusNode,
                  displayStringForOption: (option) => option,
                  optionsBuilder: (value) {
                    if (!widget.previousTitlePickerEnabled ||
                        !isEditing ||
                        _appendTarget != null) {
                      return const Iterable<String>.empty();
                    }
                    final query = _duplicateKey(value.text);
                    if (query.isEmpty) return const Iterable<String>.empty();
                    final matches = widget.previousTitles
                        .where((item) => item.trim().isNotEmpty)
                        .where((item) => _activeNote == null ||
                            _duplicateKey(item) != _duplicateKey(_activeNote!.title))
                        .where((item) => _duplicateKey(item).contains(query))
                        .toSet()
                        .toList()
                      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
                    return matches.take(6);
                  },
                  onSelected: _applyPreviousTitle,
                  fieldViewBuilder: (
                    context,
                    textEditingController,
                    focusNode,
                    onFieldSubmitted,
                  ) => TextField(
                    controller: textEditingController,
                    focusNode: focusNode,
                    readOnly: !isEditing || _appendTarget != null,
                    autofocus: false,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Color(themeTextColor),
                      fontFamily: themeFontFamily,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'عنوان',
                      border: InputBorder.none,
                    ),
                    onSubmitted: (_) => onFieldSubmitted(),
                  ),
                  optionsViewBuilder: (context, onSelected, options) => Align(
                    alignment: Alignment.topRight,
                    child: Material(
                      elevation: 5,
                      borderRadius: BorderRadius.circular(10),
                      color: Theme.of(context).colorScheme.surface,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: 180,
                          maxWidth: MediaQuery.sizeOf(context).width - 48,
                        ),
                        child: ListView(
                          padding: EdgeInsets.zero,
                          shrinkWrap: true,
                          children: options.map((option) => ListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            title: Text(
                              option,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => onSelected(option),
                          )).toList(),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: widget.pageDisplayMode == 'paged'
                ? Container(
                    color: const Color(0xFFE5E7EB),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFEFC),
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(color: const Color(0xFFD8D8D8)),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x22000000),
                            blurRadius: 7,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      child: quill.QuillEditor.basic(
                        controller: controller,
                        focusNode: _editorFocusNode,
                        scrollController: _editorScrollController,
                        config: quill.QuillEditorConfig(
                          padding: EdgeInsets.all(editorPageMargin),
                          placeholder: 'تایپ را آغاز کنید ...',
                          autoFocus: false,
                          enableInteractiveSelection: true,
                          enableSelectionToolbar: true,
                          embedBuilders: _noteEditorEmbedBuilders(onImageTap: _editEmbeddedImage),
                        ),
                      ),
                    ),
                  )
                : quill.QuillEditor.basic(
                    controller: controller,
                    focusNode: _editorFocusNode,
                    scrollController: _editorScrollController,
                    config: quill.QuillEditorConfig(
                      padding: EdgeInsets.all(editorPageMargin),
                      placeholder: 'تایپ را آغاز کنید ...',
                      autoFocus: false,
                      enableInteractiveSelection: true,
                      enableSelectionToolbar: true,
                      embedBuilders: _noteEditorEmbedBuilders(onImageTap: _editEmbeddedImage),
                    ),
                  ),
          ),
          const Divider(height: 1),
          if (audioPaths.isNotEmpty)
            SizedBox(
              height: 52,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (var i = 0; i < audioPaths.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: InputChip(
                        avatar: Icon(
                          currentlyPlayingEditorAudio == audioPaths[i]
                              ? Icons.pause_circle_filled
                              : Icons.play_circle_fill,
                        ),
                        label: Text('پخش ویس ${i + 1}'),
                        onPressed: () => playAudio(audioPaths[i]),
                        onDeleted: isEditing ? () => setState(() {
                          if (currentlyPlayingEditorAudio == audioPaths[i]) {
                            audioPlayer.stop();
                            currentlyPlayingEditorAudio = null;
                          }
                          audioPaths.removeAt(i);
                          _scheduleAutoSave();
                        }) : null,
                      ),
                    ),
                ],
              ),
            ),
        ]),
              ],
            ),
            ),
          ),
        ),
        // The editor body is resized by Scaffold for the IME. Keeping the
        // toolbar inside that resized body docks it immediately above the
        // keyboard instead of relying on bottomNavigationBar positioning.
        if (isEditing && MediaQuery.viewInsetsOf(context).bottom > 0)
          SafeArea(
            top: false,
            bottom: false,
            child: _buildEditorToolbar(),
          ),
      ]),
    ),
    ),
  );
}



List<quill.EmbedBuilder> _noteEditorEmbedBuilders({
  Future<void> Function(BuildContext, quill.EmbedContext)? onImageTap,
}) {
  return [
    NoteImageEmbedBuilder(onImageTap: onImageTap),
    ...FlutterQuillEmbeds.editorBuilders().where(
      (builder) => builder.key != 'image',
    ),
    const HorizontalRuleEmbedBuilder(),
  ];
}

class HorizontalRuleEmbedBuilder extends quill.EmbedBuilder {
  const HorizontalRuleEmbedBuilder();

  @override
  String get key => 'horizontalRule';

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Divider(
        thickness: 1.2,
        color: Theme.of(context).dividerColor,
        height: 1.2,
      ),
    );
  }

  @override
  String toPlainText(quill.Embed node) => '\n';
}

class Stroke {
  final List<Offset> points;
  final Color color;
  final double width;

  const Stroke(this.points, this.color, this.width);
}

class DrawingPage extends StatefulWidget {
  final String imagePath;

  const DrawingPage({super.key, required this.imagePath});

  @override
  State<DrawingPage> createState() => _DrawingPageState();
}

class _DrawingPageState extends State<DrawingPage> {
  final strokes = <Stroke>[];
  List<Offset> active = [];
  Color color = Colors.red;
  double width = 5;
  double activeStrokeWidth = 5;
  ui.Image? sourceImage;
  bool loadingImage = true;
  String? imageLoadError;

  @override
  void initState() {
    super.initState();
    _loadSourceImage();
  }

  Future<void> _loadSourceImage() async {
    try {
      final bytes = await File(widget.imagePath).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() {
        sourceImage = frame.image;
        loadingImage = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        imageLoadError = error.toString();
        loadingImage = false;
      });
    }
  }

  Rect _imageRect(Size viewport) {
    final image = sourceImage!;
    final sourceSize = Size(image.width.toDouble(), image.height.toDouble());
    final fitted = applyBoxFit(BoxFit.contain, sourceSize, viewport);
    return Alignment.center.inscribe(fitted.destination, Offset.zero & viewport);
  }

  Offset? _sourcePoint(Offset localPosition, Size viewport) {
    final image = sourceImage;
    if (image == null || viewport.isEmpty) return null;
    final rect = _imageRect(viewport);
    if (!rect.contains(localPosition)) return null;
    return Offset(
      (localPosition.dx - rect.left) * image.width / rect.width,
      (localPosition.dy - rect.top) * image.height / rect.height,
    );
  }

  void _startStroke(DragStartDetails details, Size viewport) {
    final image = sourceImage;
    if (image == null) return;
    final rect = _imageRect(viewport);
    final point = _sourcePoint(details.localPosition, viewport);
    if (point == null) return;
    setState(() {
      active = [point];
      // Keep brush thickness proportional to the source image, not the
      // device's current display size.
      activeStrokeWidth = width * image.width / rect.width;
    });
  }

  void _continueStroke(DragUpdateDetails details, Size viewport) {
    final point = _sourcePoint(details.localPosition, viewport);
    if (point == null || active.isEmpty) return;
    setState(() => active.add(point));
  }

  void _finishStroke() {
    if (active.isEmpty) return;
    setState(() {
      strokes.add(Stroke(List.of(active), color, activeStrokeWidth));
      active = [];
    });
  }

  Future<void> save() async {
    final image = sourceImage;
    if (image == null) return;
    try {
      // Render directly at the original file's pixel dimensions. Capturing a
      // RepaintBoundary here would bake the phone's viewport size into the
      // output and progressively reduce resolution on repeated edits.
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(
        recorder,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      );
      final painter = DrawingPainter(
        image,
        strokes,
        active,
        color,
        activeStrokeWidth,
      );
      painter.paint(canvas, Size(image.width.toDouble(), image.height.toDouble()));
      final picture = recorder.endRecording();
      final output = await picture.toImage(image.width, image.height);
      picture.dispose();
      final data = await output.toByteData(format: ui.ImageByteFormat.png);
      output.dispose();
      if (data == null) {
        throw StateError('Unable to encode the edited image.');
      }

      final dir = await getApplicationDocumentsDirectory();
      final folder = Directory('${dir.path}/notebook_images');
      if (!await folder.exists()) await folder.create(recursive: true);
      final file = File(
        '${folder.path}/drawing_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      if (mounted) Navigator.pop(context, file.path);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ذخیره تصویر انجام نشد: $error')),
        );
      }
    }
  }

  @override
  void dispose() {
    sourceImage?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('نقاشی روی عکس'),
        actions: [
          IconButton(
            onPressed: strokes.isEmpty
                ? null
                : () => setState(() => strokes.removeLast()),
            tooltip: 'بازگشت یک مرحله',
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            onPressed: () => setState(() {
              strokes.clear();
              active = [];
            }),
            tooltip: 'پاک کردن نقاشی',
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
          TextButton(
            onPressed: loadingImage || imageLoadError != null
                ? null
                : () => Navigator.pop(context, widget.imagePath),
            child: const Text('بدون نقاشی'),
          ),
          TextButton.icon(
            onPressed: loadingImage || sourceImage == null ? null : save,
            icon: const Icon(Icons.check),
            label: const Text('ذخیره'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                for (final c in [
                  Colors.red,
                  Colors.blue,
                  Colors.green,
                  Colors.yellow,
                  Colors.black,
                  Colors.white,
                ])
                  GestureDetector(
                    onTap: () => setState(() => color = c),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 5),
                      width: 27,
                      height: 27,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: color == c ? Colors.deepPurple : Colors.grey,
                          width: color == c ? 3 : 1,
                        ),
                      ),
                    ),
                  ),
                const Spacer(),
                const Text('ضخامت'),
                SizedBox(
                  width: 100,
                  child: Slider(
                    value: width,
                    min: 2,
                    max: 16,
                    onChanged: (value) => setState(() => width = value),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: loadingImage
                  ? const CircularProgressIndicator()
                  : imageLoadError != null
                      ? const Text('بارگذاری تصویر ناموفق بود.')
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final viewport = constraints.biggest;
                            return GestureDetector(
                              onPanStart: (details) =>
                                  _startStroke(details, viewport),
                              onPanUpdate: (details) =>
                                  _continueStroke(details, viewport),
                              onPanEnd: (_) => _finishStroke(),
                              child: CustomPaint(
                                size: viewport,
                                painter: DrawingPainter(
                                  sourceImage!,
                                  strokes,
                                  active,
                                  color,
                                  activeStrokeWidth,
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.all(10),
            child: Text('با انگشت روی عکس نقاشی کن و ذخیره را بزن.'),
          ),
        ],
      ),
    ),
  );
}

class DrawingPainter extends CustomPainter {
  final ui.Image sourceImage;
  final List<Stroke> strokes;
  final List<Offset> active;
  final Color color;
  final double width;

  DrawingPainter(
    this.sourceImage,
    this.strokes,
    this.active,
    this.color,
    this.width,
  );

  void _drawStroke(
    Canvas canvas,
    List<Offset> points,
    Color strokeColor,
    double strokeWidth,
  ) {
    if (points.isEmpty) return;
    final paint = Paint()
      ..color = strokeColor
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (points.length == 1) {
      canvas.drawCircle(points.first, strokeWidth / 2, Paint()..color = strokeColor);
      return;
    }
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(path, paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final sourceSize = Size(
      sourceImage.width.toDouble(),
      sourceImage.height.toDouble(),
    );
    final fitted = applyBoxFit(BoxFit.contain, sourceSize, size);
    final destination = Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & size,
    );

    canvas.drawImageRect(
      sourceImage,
      Rect.fromLTWH(0, 0, sourceSize.width, sourceSize.height),
      destination,
      Paint()..filterQuality = FilterQuality.high,
    );

    canvas.save();
    canvas.clipRect(destination);
    canvas.translate(destination.left, destination.top);
    canvas.scale(
      destination.width / sourceSize.width,
      destination.height / sourceSize.height,
    );
    for (final stroke in strokes) {
      _drawStroke(canvas, stroke.points, stroke.color, stroke.width);
    }
    _drawStroke(canvas, active, color, width);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant DrawingPainter oldDelegate) => true;
}
// CI trigger: build the latest integrated editor and note-card changes on the combined feature branch.
// Android release build requested for the combined three-feature integration.

// CI trigger: build the rounded bottom action buttons.
