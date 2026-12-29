import 'dart:async';

import 'package:material_ui/material_ui.dart';
import '../models/note.dart';

class StructureManagerPage extends StatefulWidget {
  final List<NoteFolder> folders;
  final List<Note> notes;
  final Set<String> pinnedNoteIds;
  final Future<void> Function() onCreateFolder;
  final Future<void> Function(String? folderId) onCreateTopic;
  final Future<void> Function(Note note) onEditTopic;
  final Future<void> Function(Note note) onDeleteTopic;
  final Future<void> Function(NoteFolder folder) onRenameFolder;
  final Future<void> Function(NoteFolder folder) onDeleteFolder;
  final void Function(NoteFolder folder) onOpenFolder;
  final VoidCallback onOpenAll;
  final VoidCallback onOpenNoTopic;
  final Future<void> Function(List<Note> notes, String? folderId) onMoveTopics;
  final Future<void> Function(List<Note> notes) onDeleteTopics;

  const StructureManagerPage({
    super.key,
    required this.folders,
    required this.notes,
    this.pinnedNoteIds = const <String>{},
    required this.onCreateFolder,
    required this.onCreateTopic,
    required this.onEditTopic,
    required this.onDeleteTopic,
    required this.onRenameFolder,
    required this.onDeleteFolder,
    required this.onOpenFolder,
    required this.onOpenAll,
    required this.onOpenNoTopic,
    required this.onMoveTopics,
    required this.onDeleteTopics,
  });

  @override
  State<StructureManagerPage> createState() => _StructureManagerPageState();
}

class _StructureManagerPageState extends State<StructureManagerPage> {
  // Expansion is intentionally transient: every fresh page/app launch starts
  // with all folders collapsed.
  final Set<String> _expanded = <String>{};
  final Set<String> _selectedIds = <String>{};
  String? _selectionGroup;
  Timer? _topicPressTimer;
  Offset? _topicPressOrigin;
  bool _longPressTriggered = false;

  void _startTopicPress(String group, Note note, PointerDownEvent event) {
    _topicPressTimer?.cancel();
    _topicPressOrigin = event.position;
    _longPressTriggered = false;
    _topicPressTimer = Timer(const Duration(seconds: 1), () {
      if (!mounted) return;
      final selected = _selectionGroup == group && _selectedIds.contains(note.id);
      _longPressTriggered = true;
      _toggleSelection(group, note, !selected);
    });
  }

  void _moveTopicPress(PointerMoveEvent event) {
    final origin = _topicPressOrigin;
    if (origin != null && (event.position - origin).distance > 12) {
      _topicPressTimer?.cancel();
      _topicPressTimer = null;
    }
  }

  void _endTopicPress() {
    _topicPressTimer?.cancel();
    _topicPressTimer = null;
    _topicPressOrigin = null;
  }

  @override
  void dispose() {
    _topicPressTimer?.cancel();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    await action();
    if (mounted) setState(() {});
  }

  void _toggleFolder(String group) {
    setState(() {
      if (_expanded.contains(group)) {
        _expanded.remove(group);
      } else {
        _expanded.add(group);
      }
    });
  }

  void _toggleSelection(String group, Note note, bool selected) {
    setState(() {
      // Bulk selection is deliberately limited to one folder at a time.
      if (_selectionGroup != null && _selectionGroup != group) {
        _selectedIds.clear();
      }
      _selectionGroup = group;
      if (selected) {
        _selectedIds.add(note.id);
      } else {
        _selectedIds.remove(note.id);
      }
      if (_selectedIds.isEmpty) _selectionGroup = null;
    });
  }

  void _clearSelection() {
    setState(() {
      _selectedIds.clear();
      _selectionGroup = null;
    });
  }

  Future<void> _moveSelected(List<Note> groupNotes) async {
    final selected = groupNotes.where((note) => _selectedIds.contains(note.id)).toList();
    if (selected.isEmpty) return;

    final destination = await showDialog<String?>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('انتقال ${selected.length} موضوع به پوشه'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  leading: const Icon(Icons.inbox_outlined),
                  title: const Text('بدون پوشه'),
                  onTap: () => Navigator.pop(dialogContext, ''),
                ),
                ...widget.folders.map((folder) => ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(folder.name),
                  onTap: () => Navigator.pop(dialogContext, folder.id),
                )),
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
      ),
    );

    if (destination == null) return;
    await widget.onMoveTopics(selected, destination.isEmpty ? null : destination);
    if (mounted) _clearSelection();
  }

  Future<void> _deleteSelected(List<Note> groupNotes) async {
    final selected = groupNotes.where((note) => _selectedIds.contains(note.id)).toList();
    if (selected.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف گروهی موضوعات'),
          content: Text(
            '${selected.length} موضوع انتخاب‌شده به همراه تصاویرشان به سطل زباله منتقل شوند؟',
          ),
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
      ),
    );

    if (confirmed != true) return;
    await widget.onDeleteTopics(selected);
    if (mounted) _clearSelection();
  }

  @override
  Widget build(BuildContext context) {
    final allNotes = List<Note>.of(widget.notes)
      ..sort((a, b) => b.updated.compareTo(a.updated));
    final noTopic = widget.notes
        .where((note) => !widget.pinnedNoteIds.contains(note.id) &&
            (note.folderId == null || note.title.trim().isEmpty))
        .toList()
      ..sort((a, b) => b.updated.compareTo(a.updated));
    final folders = List<NoteFolder>.of(widget.folders)
      ..sort((a, b) => a.name.compareTo(b.name));

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('مدیریت ساختار دفترچه'),
          actions: [
            IconButton(
              tooltip: 'ایجاد پوشه',
              onPressed: () => _run(widget.onCreateFolder),
              icon: const Icon(Icons.create_new_folder_outlined),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _run(() => widget.onCreateTopic(null)),
          icon: const Icon(Icons.note_add_outlined),
          label: const Text('موضوع جدید'),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 100),
          children: [
            _folderSection(
              group: '__all__',
              title: 'همه',
              notes: allNotes,
              folderId: null,
              isAll: true,
            ),
            _folderSection(
              group: '__no_topic__',
              title: 'بدون موضوع',
              notes: noTopic,
              folderId: null,
              isNoTopic: true,
            ),
            const Divider(height: 24),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'پوشه‌ها',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _run(widget.onCreateFolder),
                  icon: const Icon(Icons.create_new_folder_outlined),
                  label: const Text('پوشه جدید'),
                ),
              ],
            ),
            if (folders.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('هنوز پوشه‌ای ساخته نشده است.', textAlign: TextAlign.center),
              ),
            ...folders.map((folder) {
              final children = widget.notes
                  .where((note) => note.folderId == folder.id)
                  .toList()
                ..sort((a, b) => b.updated.compareTo(a.updated));
              return _folderSection(
                group: folder.id,
                title: folder.name,
                notes: children,
                folderId: folder.id,
                folder: folder,
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _folderMenu(NoteFolder folder) {
    return Transform.translate(
      // In RTL layouts the trailing control sits on the physical left.
      offset: const Offset(-5, 0),
      child: PopupMenuButton<String>(
        tooltip: 'گزینه‌های پوشه',
        padding: EdgeInsets.zero,
        iconSize: 19,
        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        icon: const Icon(Icons.more_vert),
        onSelected: (value) {
          if (value == 'open') widget.onOpenFolder(folder);
          if (value == 'add') _run(() => widget.onCreateTopic(folder.id));
          if (value == 'rename') _run(() => widget.onRenameFolder(folder));
          if (value == 'delete') _run(() => widget.onDeleteFolder(folder));
        },
        itemBuilder: (context) => [
          _menuItem('open', 'ورود به پوشه'),
          _menuItem('add', 'ایجاد موضوع در پوشه'),
          _menuItem('rename', 'تغییر نام پوشه'),
          _menuItem('delete', 'حذف پوشه'),
        ],
      ),
    );
  }

  PopupMenuItem<String> _menuItem(String value, String label) {
    return PopupMenuItem<String>(
      value: value,
      height: 34,
      child: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }

  Widget _folderSection({
    required String group,
    required String title,
    required List<Note> notes,
    required String? folderId,
    bool isUnfiled = false,
    bool isAll = false,
    bool isNoTopic = false,
    NoteFolder? folder,
  }) {
    final expanded = _expanded.contains(group);
    final selectedCount = notes.where((note) => _selectedIds.contains(note.id)).length;
    final selecting = _selectionGroup == group && _selectedIds.isNotEmpty;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          ListTile(
            leading: Icon(
              isAll
                  ? Icons.all_inclusive
                  : isNoTopic
                      ? Icons.topic_outlined
                      : isUnfiled
                          ? (expanded ? Icons.inbox : Icons.inbox_outlined)
                          : (expanded ? Icons.folder_open_outlined : Icons.folder_outlined),
            ),
            title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${notes.length} موضوع'),
            onTap: isAll
                ? widget.onOpenAll
                : isNoTopic
                    ? widget.onOpenNoTopic
                    : () => _toggleFolder(group),
            trailing: (isAll || isNoTopic)
                ? IconButton(
                    tooltip: _selectionGroup == group
                        ? 'پایان انتخاب گروهی'
                        : 'شروع انتخاب گروهی',
                    onPressed: () {
                      setState(() {
                        if (_selectionGroup == group) {
                          _selectedIds.clear();
                          _selectionGroup = null;
                        } else {
                          _selectedIds.clear();
                          _selectionGroup = group;
                          _expanded.add(group);
                        }
                      });
                    },
                    icon: Icon(
                      _selectionGroup == group
                          ? Icons.checklist
                          : Icons.library_add_check_outlined,
                    ),
                  )
                : isUnfiled
                    ? IconButton(
                        tooltip: 'ایجاد موضوع بدون پوشه',
                        onPressed: () => _run(() => widget.onCreateTopic(null)),
                        icon: const Icon(Icons.add_circle_outline),
                      )
                    : _folderMenu(folder!),
          ),
          if (expanded) ...[
            const Divider(height: 1, indent: 16),
            if (selecting)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: Row(
                  children: [
                    Text('$selectedCount موضوع انتخاب شده'),
                    const Spacer(),
                    TextButton(
                      onPressed: _clearSelection,
                      child: const Text('لغو انتخاب', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
            if (notes.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(52, 12, 16, 12),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    isAll
                        ? 'هنوز موضوعی ثبت نشده است.'
                        : isNoTopic
                            ? 'موضوعی بدون عنوان یا پوشه وجود ندارد.'
                            : isUnfiled
                                ? 'موضوع بدون پوشه‌ای وجود ندارد.'
                                : 'این پوشه هنوز موضوعی ندارد.',
                    style: const TextStyle(color: Colors.grey),
                  ),
                ),
              ),
            ...notes.map((note) => _topicTile(group, note, notes)),
            if (!isUnfiled && !isAll && !isNoTopic)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => _run(() => widget.onCreateTopic(folderId)),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('افزودن موضوع'),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _topicTile(String group, Note note, List<Note> groupNotes) {
    final selected = _selectionGroup == group && _selectedIds.contains(note.id);
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Listener(
        onPointerDown: (event) => _startTopicPress(group, note, event),
        onPointerMove: _moveTopicPress,
        onPointerUp: (_) => _endTopicPress(),
        onPointerCancel: (_) {
          _endTopicPress();
          _longPressTriggered = false;
        },
        child: ListTile(
        dense: true,
        visualDensity: const VisualDensity(vertical: -1),
        selected: selected,
        selectedTileColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.10),
        leading: Icon(
          selected ? Icons.check_circle : Icons.note_alt_outlined,
          size: 21,
          color: selected ? Theme.of(context).colorScheme.primary : null,
        ),
        title: Text(
          note.title.trim().isEmpty ? 'بدون عنوان' : note.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          () {
            final updatedAt = note.updated.toLocal().toString().substring(0, 16);
            final normalizedBody = note.body
                .replaceAll(RegExp(r'<[^>]*>'), ' ')
                .replaceAll('&nbsp;', ' ')
                .trim();
            final wordCount = normalizedBody.isEmpty
                ? 0
                : normalizedBody.split(RegExp(r'\s+')).where((word) => word.isNotEmpty).length;
            final imageCount = note.images.length;
            return '$updatedAt  •  $wordCount کلمه  •  $imageCount عکس';
          }(),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11),
        ),
        onTap: () {
          if (_longPressTriggered) {
            _longPressTriggered = false;
            return;
          }
          if (_selectionGroup == group) {
            _toggleSelection(group, note, !selected);
          } else {
            _run(() => widget.onEditTopic(note));
          }
        },
        onLongPress: () {
          _endTopicPress();
          _longPressTriggered = true;
          if (group == '__all__' || group == '__no_topic__') {
            if (_selectionGroup != group) {
              setState(() {
                _selectedIds.clear();
                _selectionGroup = group;
              });
            }
            _toggleSelection(group, note, !selected);
          }
        },
        trailing: Transform.translate(
          offset: const Offset(-5, 0),
          child: PopupMenuButton<String>(
            tooltip: 'گزینه‌های موضوع',
            padding: EdgeInsets.zero,
            iconSize: 18,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            icon: const Icon(Icons.more_vert),
            onSelected: (value) {
              if (value == 'delete_selected') _deleteSelected(groupNotes);
              if (value == 'move_selected') _moveSelected(groupNotes);
              if (value == 'edit') _run(() => widget.onEditTopic(note));
              if (value == 'delete') _run(() => widget.onDeleteTopic(note));
            },
            itemBuilder: (context) => [
              if (_selectionGroup == group && _selectedIds.isNotEmpty) ...[
                _menuItem('delete_selected', 'انتقال موضوعات انتخاب‌شده به سطل زباله'),
                _menuItem('move_selected', 'انتقال موضوعات انتخاب‌شده'),
              ],
              _menuItem('edit', 'ویرایش موضوع'),
              _menuItem('delete', 'انتقال موضوع به سطل زباله'),
            ],
          ),
        ),
        ),
      ),
    );
  }
}
