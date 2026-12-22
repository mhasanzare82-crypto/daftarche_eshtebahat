import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/note.dart';
import '../models/trash_entry.dart';
import '../widgets/home_widget_sync.dart';

/// Single persistence boundary for notebook data.
/// Keeps the existing SharedPreferences keys to preserve user data.
class NotebookRepository {
  static const _notesKey = 'notebook_notes';
  static const _themesKey = 'notebook_themes';
  static const _foldersKey = 'notebook_folders';
  static const _trashKey = 'notebook_trash_entries';
  static const _fontsKey = 'notebook_custom_fonts';
  static const _randomThemesKey = 'notebook_random_theme_names';
  static const _pinnedNotesKey = 'notebook_pinned_note_ids';
  static const _pinnedFoldersKey = 'notebook_pinned_folder_ids';
  static const _textColorPaletteKey = 'notebook_text_color_palette';
  static const _appInterfaceFontKey = 'notebook_app_interface_font_family';
  static const _appThemeKey = 'notebook_app_theme';
  static const _appBackgroundImagePathKey = 'notebook_app_background_image_path';
  static const _appBackgroundImageOpacityKey = 'notebook_app_background_image_opacity';
  static const _globalThemeAppliedKey = 'notebook_global_theme_applied';
  static const _quickWidgetNoteId = 'quick_note_widget_entries';

  Future<List<Note>> loadNotes() async {
    final prefs = await SharedPreferences.getInstance();
    // Quick Note writes through Android SharedPreferences directly. Reload the
    // plugin cache before reading so Flutter sees native writes immediately.
    await prefs.reload();
    return _decodeList(prefs.getString(_notesKey), Note.fromJson);
  }

  Future<List<NoteTheme>> loadThemes() async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeList(prefs.getString(_themesKey), NoteTheme.fromJson);
  }

  Future<List<NoteFolder>> loadFolders() async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeList(prefs.getString(_foldersKey), NoteFolder.fromJson);
  }

  Future<List<TrashEntry>> loadTrashEntries() async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeList(prefs.getString(_trashKey), TrashEntry.fromJson);
  }

  Future<void> saveTrashEntries(List<TrashEntry> values) async {
    await _save(_trashKey, values.map((entry) => entry.toJson()).toList());
  }

  Future<List<String>> loadPinnedNoteIds() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_pinnedNotesKey) ?? <String>[];
  }

  Future<List<String>> loadPinnedFolderIds() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_pinnedFoldersKey) ?? <String>[];
  }

  Future<void> savePinnedNoteIds(List<String> values) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setStringList(_pinnedNotesKey, values)) {
      throw StateError('Unable to persist pinned notes');
    }
    await HomeWidgetSync.refresh();
  }

  Future<void> savePinnedFolderIds(List<String> values) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setStringList(_pinnedFoldersKey, values)) {
      throw StateError('Unable to persist pinned folders');
    }
  }

  Future<List<int>> loadTextColorPalette() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_textColorPaletteKey) ?? <String>[]).map((value) => int.tryParse(value)).whereType<int>().toList();
  }

  Future<void> saveTextColorPalette(List<int> values) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setStringList(_textColorPaletteKey, values.map((value) => value.toString()).toList())) {
      throw StateError('Unable to persist text color palette');
    }
  }

  Future<String> loadAppInterfaceFontFamily() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_appInterfaceFontKey) ?? 'sans-serif';
  }

  Future<void> saveAppInterfaceFontFamily(String value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_appInterfaceFontKey, value)) {
      throw StateError('Unable to persist app interface font');
    }
  }

  Future<String> loadAppTheme() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_appThemeKey) ?? 'دودی';
  }

  Future<void> saveAppTheme(String value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_appThemeKey, value)) {
      throw StateError('Unable to persist app theme');
    }
  }

  Future<String?> loadAppBackgroundImagePath() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_appBackgroundImagePathKey);
  }

  Future<void> saveAppBackgroundImagePath(String? value) async {
    final prefs = await SharedPreferences.getInstance();
    final success = value == null || value.isEmpty
        ? await prefs.remove(_appBackgroundImagePathKey)
        : await prefs.setString(_appBackgroundImagePathKey, value);
    if (!success) throw StateError('Unable to persist app background image path');
  }

  Future<double> loadAppBackgroundImageOpacity() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getDouble(_appBackgroundImageOpacityKey) ?? 35.0;
    return value.clamp(0.0, 100.0).toDouble();
  }

  Future<void> saveAppBackgroundImageOpacity(double value) async {
    final normalized = value.clamp(0.0, 100.0).toDouble();
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setDouble(_appBackgroundImageOpacityKey, normalized)) {
      throw StateError('Unable to persist app background image opacity');
    }
  }

  Future<bool> loadGlobalThemeApplied() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_globalThemeAppliedKey) ?? false;
  }

  Future<void> saveGlobalThemeApplied(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_globalThemeAppliedKey, value)) {
      throw StateError('Unable to persist global note theme setting');
    }
  }

  static const _globalNoteThemeKey = 'notebook_global_note_theme';

  Future<NoteTheme?> loadGlobalNoteTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_globalNoteThemeKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return NoteTheme.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  Future<void> saveGlobalNoteTheme(NoteTheme? value) async {
    final prefs = await SharedPreferences.getInstance();
    final success = value == null
        ? await prefs.remove(_globalNoteThemeKey)
        : await prefs.setString(_globalNoteThemeKey, jsonEncode(value.toJson()));
    if (!success) throw StateError('Unable to persist global note theme');
  }

  static const _fullCardPreviewKey = 'notebook_full_card_preview';
  static const _smartQuoteCardEnabledKey = 'notebook_smart_quote_card_enabled';
  static const _previousTitlePickerEnabledKey = 'notebook_previous_title_picker_enabled';

  Future<bool> loadFullCardPreview() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_fullCardPreviewKey) ?? false;
  }

  Future<void> saveFullCardPreview(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_fullCardPreviewKey, value)) {
      throw StateError('Unable to persist full card preview setting');
    }
  }



  Future<bool> loadPreviousTitlePickerEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_previousTitlePickerEnabledKey) ?? true;
  }

  Future<void> savePreviousTitlePickerEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_previousTitlePickerEnabledKey, value)) {
      throw StateError('Unable to persist previous title picker setting');
    }
  }

  Future<bool> loadSmartQuoteCardEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    // Keep the existing smart quote card visible for users who have not changed this setting.
    return prefs.getBool(_smartQuoteCardEnabledKey) ?? true;
  }

  Future<void> saveSmartQuoteCardEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_smartQuoteCardEnabledKey, value)) {
      throw StateError('Unable to persist smart quote card setting');
    }
  }

  static const _widgetSelectedNoteIdsKey = 'notebook_widget_selected_note_ids';
  static const _widgetSelectedFolderIdsKey = 'notebook_widget_selected_folder_ids';
  static const _widgetSelectionConfiguredKey = 'notebook_widget_selection_configured';

  Future<List<String>> loadQuickNoteCustomTitles() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return _decodeStringList(prefs.getString('quick_note_custom_titles'));
  }

  Future<List<String>> loadWidgetSelectedNoteIds() async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeStringList(prefs.getString(_widgetSelectedNoteIdsKey));
  }

  Future<List<String>> loadWidgetSelectedFolderIds() async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeStringList(prefs.getString(_widgetSelectedFolderIdsKey));
  }

  Future<void> saveWidgetContentSelection({
    required List<String> noteIds,
    required List<String> folderIds,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final uniqueNoteIds = noteIds.toSet().toList();
    final uniqueFolderIds = folderIds.toSet().toList();
    final noteSaved = await prefs.setString(
      _widgetSelectedNoteIdsKey,
      jsonEncode(uniqueNoteIds),
    );
    final folderSaved = await prefs.setString(
      _widgetSelectedFolderIdsKey,
      jsonEncode(uniqueFolderIds),
    );
    final configuredSaved = await prefs.setBool(
      _widgetSelectionConfiguredKey,
      true,
    );
    if (!noteSaved || !folderSaved || !configuredSaved) {
      throw StateError('Unable to persist widget content selection');
    }

    // Invalidate the previous random item so the next widget refresh selects
    // from the newly configured source set.
    await prefs.remove('smart_quote_widget_note_id');
    await prefs.remove('smart_quote_widget_title');
    await prefs.remove('smart_quote_widget_text');
    await HomeWidgetSync.refresh();
  }

  List<String> _decodeStringList(String? raw) {
    if (raw == null || raw.isEmpty) return <String>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <String>[];
      return decoded.whereType<String>().toList();
    } catch (_) {
      return <String>[];
    }
  }

  static const _editorBackgroundOpacityKey = 'notebook_editor_background_image_opacity';
  static const _editorBackgroundBlurKey = 'notebook_editor_background_image_blur';

  Future<double> loadEditorBackgroundOpacity() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getDouble(_editorBackgroundOpacityKey) ?? 100.0)
        .clamp(0.0, 100.0).toDouble();
  }

  Future<void> saveEditorBackgroundOpacity(double value) async {
    final normalized = value.clamp(0.0, 100.0).toDouble();
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setDouble(_editorBackgroundOpacityKey, normalized)) {
      throw StateError('Unable to persist editor background opacity');
    }
  }

  Future<double> loadEditorBackgroundBlur() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getDouble(_editorBackgroundBlurKey) ?? 0.0)
        .clamp(0.0, 100.0).toDouble();
  }

  Future<void> saveEditorBackgroundBlur(double value) async {
    final normalized = value.clamp(0.0, 100.0).toDouble();
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setDouble(_editorBackgroundBlurKey, normalized)) {
      throw StateError('Unable to persist editor background blur');
    }
  }

  static const _editorLineSpacingKey = 'notebook_editor_line_spacing';
  static const _editorPageMarginKey = 'notebook_editor_page_margin';

  Future<double> loadEditorLineSpacing() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_editorLineSpacingKey) ?? 2.0;
  }

  Future<void> saveEditorLineSpacing(double value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setDouble(_editorLineSpacingKey, value)) {
      throw StateError('Unable to persist editor line spacing');
    }
  }

  Future<double> loadEditorPageMargin() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_editorPageMarginKey) ?? 14.0;
  }

  Future<void> saveEditorPageMargin(double value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setDouble(_editorPageMarginKey, value)) {
      throw StateError('Unable to persist editor page margin');
    }
  }

  static const _editorToolbarOrderKey = 'notebook_editor_toolbar_order';

  Future<List<String>> loadEditorToolbarOrder() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_editorToolbarOrderKey) ?? <String>[];
  }

  Future<void> saveEditorToolbarOrder(List<String> values) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setStringList(_editorToolbarOrderKey, values)) {
      throw StateError('Unable to persist editor toolbar order');
    }
  }

  Future<List<String>> loadRandomThemeNames() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_randomThemesKey) ?? <String>[];
  }

  Future<void> saveRandomThemeNames(List<String> values) async {
    final prefs = await SharedPreferences.getInstance();
    final success = await prefs.setStringList(_randomThemesKey, values);
    if (!success) throw StateError('Unable to persist random theme selection');
  }

  Future<Map<String, String>> loadCustomFonts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_fontsKey);
    if (raw == null || raw.isEmpty) return <String, String>{};
    try { return Map<String, String>.from(jsonDecode(raw) as Map); }
    catch (_) { return <String, String>{}; }
  }

  static const _pageDisplayModeKey = 'notebook_page_display_mode';

  Future<String> loadPageDisplayMode() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_pageDisplayModeKey);
    return value == 'paged' ? 'paged' : 'scroll';
  }

  Future<void> savePageDisplayMode(String value) async {
    if (value != 'scroll' && value != 'paged') {
      throw ArgumentError.value(value, 'value', 'Unsupported page display mode');
    }
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_pageDisplayModeKey, value)) {
      throw StateError('Unable to persist page display mode');
    }
  }

  Future<void> saveNotes(List<Note> values) async {
    // Quick Note writes directly from its native Android Activity. If Flutter
    // was already running in the background, its in-memory list can be stale.
    // Merge the latest native widget entry before writing the full notebook so
    // a later Flutter save cannot silently overwrite text just captured there.
    final prefs = await SharedPreferences.getInstance();
    final storedNotes = _decodeList(prefs.getString(_notesKey), Note.fromJson);
    final quickNotes = storedNotes
        .where((note) => note.id == _quickWidgetNoteId)
        .toList();
    final latestQuickNote = quickNotes.isEmpty ? null : quickNotes.first;
    final notesToSave = List<Note>.of(values);
    if (latestQuickNote != null) {
      final currentIndex = notesToSave.indexWhere(
        (note) => note.id == _quickWidgetNoteId,
      );
      if (currentIndex == -1) {
        notesToSave.add(latestQuickNote);
      } else if (latestQuickNote.updated.isAfter(notesToSave[currentIndex].updated)) {
        notesToSave[currentIndex] = latestQuickNote;
      }
    }
    await _save(_notesKey, notesToSave.map((e) => e.toJson()).toList());
    await HomeWidgetSync.refresh();
  }

  Future<void> saveThemes(List<NoteTheme> values) => _save(_themesKey, values.map((e) => e.toJson()).toList());
  Future<void> saveFolders(List<NoteFolder> values) async {
    await _save(_foldersKey, values.map((e) => e.toJson()).toList());
    await HomeWidgetSync.refresh();
  }
  Future<void> saveCustomFonts(Map<String, String> values) => _save(_fontsKey, values);

  Future<void> _save(String key, Object value) async {
    final prefs = await SharedPreferences.getInstance();
    final success = await prefs.setString(key, jsonEncode(value));
    if (!success) throw StateError('Unable to persist notebook data: $key');
  }

  List<T> _decodeList<T>(String? raw, T Function(Map<String, dynamic>) fromJson) {
    if (raw == null || raw.isEmpty) return <T>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <T>[];
      return decoded.whereType<Map>().map((item) => fromJson(Map<String, dynamic>.from(item))).toList();
    } catch (_) { return <T>[]; }
  }
}
