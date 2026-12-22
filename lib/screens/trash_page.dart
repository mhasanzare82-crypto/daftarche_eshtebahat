import 'package:material_ui/material_ui.dart';
import '../models/trash_entry.dart';

class TrashPage extends StatefulWidget {
  final List<TrashEntry> entries;
  final Future<void> Function(TrashEntry entry) onRestore;
  final Future<void> Function(TrashEntry entry) onDeleteForever;
  final Future<void> Function() onEmptyTrash;

  const TrashPage({
    super.key,
    required this.entries,
    required this.onRestore,
    required this.onDeleteForever,
    required this.onEmptyTrash,
  });

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  late List<TrashEntry> _entries;

  @override
  void initState() {
    super.initState();
    _entries = List<TrashEntry>.of(widget.entries);
  }

  Future<void> _restore(TrashEntry entry) async {
    try {
      await widget.onRestore(entry);
      if (mounted) setState(() => _entries.removeWhere((item) => item.id == entry.id));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('بازیابی انجام نشد: $error')),
        );
      }
    }
  }

  Future<void> _deleteForever(TrashEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف دائمی؟'),
        content: const Text('این مورد و تصاویرش برای همیشه حذف می‌شوند.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('حذف دائمی'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.onDeleteForever(entry);
      if (mounted) setState(() => _entries.removeWhere((item) => item.id == entry.id));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('حذف دائمی انجام نشد: $error')),
        );
      }
    }
  }

  Future<void> _emptyTrash() async {
    try {
      await widget.onEmptyTrash();
      if (mounted) setState(_entries.clear);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تخلیه سطل زباله انجام نشد: $error')),
        );
      }
    }
  }

  Future<void> _confirmEmpty(BuildContext context) async {
    if (_entries.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تخلیه کامل سطل زباله؟'),
        content: const Text(
          'تمام یادداشت‌ها، پوشه‌ها و تصاویر آن‌ها برای همیشه از حافظه برنامه حذف می‌شوند. این عملیات قابل بازگشت نیست.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('تخلیه کامل'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _emptyTrash();
  }

  @override
  Widget build(BuildContext context) {
    final ordered = List<TrashEntry>.of(_entries)
      ..sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text('سطل زباله (${_entries.length})'),
          actions: [
            TextButton.icon(
              onPressed: _entries.isEmpty ? null : () => _confirmEmpty(context),
              icon: const Icon(Icons.delete_forever_outlined),
              label: const Text('تخلیه'),
            ),
          ],
        ),
        body: ordered.isEmpty
            ? const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.delete_outline, size: 44),
                    SizedBox(height: 10),
                    Text('سطل زباله خالی است.'),
                  ],
                ),
              )
            : ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: ordered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final entry = ordered[index];
                  final title = entry.isFolder
                      ? entry.folder!.name
                      : (entry.note!.title.trim().isEmpty
                          ? 'یادداشت بدون عنوان'
                          : entry.note!.title);
                  final subtitle = entry.isFolder
                      ? '${entry.folderNotes.length} یادداشت همراه پوشه'
                      : 'حذف‌شده در ${entry.deletedAt.toLocal().toString().substring(0, 16)}';
                  return Card(
                    child: ListTile(
                      leading: Icon(entry.isFolder
                          ? Icons.folder_delete_outlined
                          : Icons.note_alt_outlined),
                      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(subtitle),
                      trailing: PopupMenuButton<String>(
                        tooltip: 'عملیات',
                        onSelected: (value) async {
                          if (value == 'restore') await _restore(entry);
                          if (value == 'delete') await _deleteForever(entry);
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'restore',
                            child: ListTile(
                              dense: true,
                              leading: Icon(Icons.restore),
                              title: Text('بازیابی'),
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: ListTile(
                              dense: true,
                              leading: Icon(Icons.delete_forever_outlined),
                              title: Text('حذف دائمی'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}
