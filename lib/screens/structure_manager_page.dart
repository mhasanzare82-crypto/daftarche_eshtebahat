import 'package:material_ui/material_ui.dart';
import '../models/note.dart';

class StructureManagerPage extends StatefulWidget {
  final List<NoteFolder> folders;
  final List<Note> notes;
  final Future<void> Function() onCreateFolder;
  final Future<void> Function(String? folderId) onCreateTopic;
  final Future<void> Function(Note note) onEditTopic;
  final Future<void> Function(Note note) onDeleteTopic;
  final Future<void> Function(NoteFolder folder) onRenameFolder;
  final Future<void> Function(NoteFolder folder) onDeleteFolder;
  final void Function(NoteFolder folder) onOpenFolder;

  const StructureManagerPage({
    super.key,
    required this.folders,
    required this.notes,
    required this.onCreateFolder,
    required this.onCreateTopic,
    required this.onEditTopic,
    required this.onDeleteTopic,
    required this.onRenameFolder,
    required this.onDeleteFolder,
    required this.onOpenFolder,
  });

  @override
  State<StructureManagerPage> createState() => _StructureManagerPageState();
}

class _StructureManagerPageState extends State<StructureManagerPage> {
  final Set<String> _expanded = <String>{};

  @override
  void initState() {
    super.initState();
    _expanded.addAll(widget.folders.map((folder) => folder.id));
  }

  Future<void> _run(Future<void> Function() action) async {
    await action();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final unfiled = widget.notes.where((note) => note.folderId == null).toList()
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
            _sectionHeader(
              icon: Icons.inbox_outlined,
              title: 'موضوعات بدون پوشه',
              count: unfiled.length,
              onAdd: () => widget.onCreateTopic(null),
            ),
            if (unfiled.isNotEmpty)
              ...unfiled.map((note) => _topicTile(note)),
            if (unfiled.isEmpty)
              const Padding(
                padding: EdgeInsets.only(right: 44, top: 4, bottom: 12),
                child: Text('موضوعی در این بخش وجود ندارد.', style: TextStyle(color: Colors.grey)),
              ),
            const Divider(height: 24),
            Row(
              children: [
                const Expanded(
                  child: Text('پوشه‌ها', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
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
              final children = widget.notes.where((note) => note.folderId == folder.id).toList()
                ..sort((a, b) => b.updated.compareTo(a.updated));
              final expanded = _expanded.contains(folder.id);
              return Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(expanded ? Icons.folder_open_outlined : Icons.folder_outlined),
                      title: Text(folder.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${children.length} موضوع'),
                      onTap: () {
                        setState(() {
                          if (expanded) {
                            _expanded.remove(folder.id);
                          } else {
                            _expanded.add(folder.id);
                          }
                        });
                      },
                      trailing: PopupMenuButton<String>(
                        onSelected: (value) {
                          if (value == 'open') widget.onOpenFolder(folder);
                          if (value == 'add') _run(() => widget.onCreateTopic(folder.id));
                          if (value == 'rename') _run(() => widget.onRenameFolder(folder));
                          if (value == 'delete') _run(() => widget.onDeleteFolder(folder));
                        },
                        itemBuilder: (context) => const [
                          PopupMenuItem(value: 'open', child: Text('ورود به پوشه')),
                          PopupMenuItem(value: 'add', child: Text('ایجاد موضوع در پوشه')),
                          PopupMenuItem(value: 'rename', child: Text('تغییر نام پوشه')),
                          PopupMenuItem(value: 'delete', child: Text('حذف پوشه')),
                        ],
                      ),
                    ),
                    if (expanded) ...[
                      const Divider(height: 1, indent: 16),
                      if (children.isEmpty)
                        const Padding(
                          padding: EdgeInsets.fromLTRB(52, 12, 16, 12),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Text('این پوشه هنوز موضوعی ندارد.', style: TextStyle(color: Colors.grey)),
                          ),
                        ),
                      ...children.map(_topicTile),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => _run(() => widget.onCreateTopic(folder.id)),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('افزودن موضوع'),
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

  Widget _sectionHeader({
    required IconData icon,
    required String title,
    required int count,
    required Future<void> Function() onAdd,
  }) => Row(
    children: [
      Icon(icon, size: 21),
      const SizedBox(width: 8),
      Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold))),
      Text('$count'),
      IconButton(tooltip: 'ایجاد موضوع', onPressed: () => _run(onAdd), icon: const Icon(Icons.add_circle_outline)),
    ],
  );

  Widget _topicTile(Note note) => Padding(
    padding: const EdgeInsets.only(right: 34),
    child: ListTile(
      dense: true,
      leading: const Icon(Icons.topic_outlined, size: 20),
      title: Text(note.title.trim().isEmpty ? 'بدون عنوان' : note.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(note.updated.toLocal().toString().substring(0, 16), style: const TextStyle(fontSize: 11)),
      onTap: () => _run(() => widget.onEditTopic(note)),
      trailing: PopupMenuButton<String>(
        onSelected: (value) {
          if (value == 'edit') _run(() => widget.onEditTopic(note));
          if (value == 'delete') _run(() => widget.onDeleteTopic(note));
        },
        itemBuilder: (context) => const [
          PopupMenuItem(value: 'edit', child: Text('ویرایش موضوع')),
          PopupMenuItem(value: 'delete', child: Text('حذف موضوع')),
        ],
      ),
    ),
  );
}
