import 'package:material_ui/material_ui.dart';
import '../models/note.dart';

class WidgetSettingsPage extends StatefulWidget {
  final List<Note> notes;
  final List<NoteFolder> folders;
  final List<String> initialSelectedNoteIds;
  final List<String> initialSelectedFolderIds;
  final Future<void> Function(List<String> noteIds, List<String> folderIds) onSave;

  const WidgetSettingsPage({
    super.key,
    required this.notes,
    required this.folders,
    required this.initialSelectedNoteIds,
    required this.initialSelectedFolderIds,
    required this.onSave,
  });

  @override
  State<WidgetSettingsPage> createState() => _WidgetSettingsPageState();
}

class _WidgetSettingsPageState extends State<WidgetSettingsPage> {
  late final Set<String> selectedNoteIds;
  late final Set<String> selectedFolderIds;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    final existingNoteIds = widget.notes.map((note) => note.id).toSet();
    final existingFolderIds = widget.folders.map((folder) => folder.id).toSet();
    selectedNoteIds = widget.initialSelectedNoteIds.where(existingNoteIds.contains).toSet();
    selectedFolderIds = widget.initialSelectedFolderIds.where(existingFolderIds.contains).toSet();
  }

  Future<void> save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await widget.onSave(selectedNoteIds.toList(), selectedFolderIds.toList());
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تنظیمات ویجت ذخیره شد.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ذخیره تنظیمات ویجت ناموفق بود: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sortedFolders = List<NoteFolder>.of(widget.folders)
      ..sort((a, b) => a.name.compareTo(b.name));
    final sortedNotes = List<Note>.of(widget.notes)
      ..sort((a, b) => a.title.trim().compareTo(b.title.trim()));

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('تنظیمات ویجت'),
          leading: IconButton(
            tooltip: 'بازگشت',
            onPressed: saving ? null : () => Navigator.of(context).pop(),
            icon: const Icon(Icons.arrow_back),
          ),
        ),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'منابعی را که ویجت در حالت رندوم از میان آن‌ها محتوا انتخاب می‌کند، در بخش زیر مشخص کن.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                              child: Row(
                                children: [
                                  Icon(Icons.shuffle, color: Theme.of(context).colorScheme.primary),
                                  const SizedBox(width: 8),
                                  const Expanded(
                                    child: Text(
                                      'تنظیمات حالت رندوم',
                                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Padding(
                              padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
                              child: Text(
                                'پوشه‌ها و نوشته‌هایی را انتخاب کن که دکمه رندوم از میان محتوای آن‌ها انتخاب کند.',
                                style: TextStyle(fontSize: 12, color: Colors.grey),
                              ),
                            ),
                                                _sectionHeader(context, 'پوشه‌ها', Icons.folder_outlined, selectedFolderIds.length),
                    if (sortedFolders.isEmpty)
                      const ListTile(dense: true, title: Text('هنوز پوشه‌ای ساخته نشده است.'))
                    else
                      ...sortedFolders.map((folder) {
                        final count = widget.notes.where((note) => note.folderId == folder.id).length;
                        return CheckboxListTile(
                          value: selectedFolderIds.contains(folder.id),
                          title: Text(folder.name),
                          subtitle: Text('$count نوشته'),
                          secondary: const Icon(Icons.folder_outlined),
                          controlAffinity: ListTileControlAffinity.leading,
                          onChanged: saving ? null : (checked) => setState(() {
                            if (checked == true) {
                              selectedFolderIds.add(folder.id);
                            } else {
                              selectedFolderIds.remove(folder.id);
                            }
                          }),
                        );
                      }),
                    const Divider(height: 24),
                    _sectionHeader(context, 'نوشته‌ها', Icons.notes_outlined, selectedNoteIds.length),
                    if (sortedNotes.isEmpty)
                      const ListTile(dense: true, title: Text('هنوز نوشته‌ای وجود ندارد.'))
                    else
                      ...sortedNotes.map((note) {
                        final matchingFolderNames = widget.folders
                            .where((folder) => folder.id == note.folderId)
                            .map((folder) => folder.name)
                            .toList();
                        final folderName = matchingFolderNames.isEmpty
                            ? null
                            : matchingFolderNames.first;
                        return CheckboxListTile(
                          value: selectedNoteIds.contains(note.id),
                          title: Text(
                            note.title.trim().isEmpty ? 'بدون عنوان' : note.title.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            folderName ?? (note.folderId == null ? 'بدون پوشه' : 'پوشه حذف‌شده'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          secondary: const Icon(Icons.description_outlined),
                          controlAffinity: ListTileControlAffinity.leading,
                          onChanged: saving ? null : (checked) => setState(() {
                            if (checked == true) {
                              selectedNoteIds.add(note.id);
                            } else {
                              selectedNoteIds.remove(note.id);
                            }
                          }),
                        );
                      }),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'تعداد منابع انتخاب‌شده: ${selectedFolderIds.length + selectedNoteIds.length}',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'اگر یک نوشته هم جداگانه و هم از طریق پوشه انتخاب شود، فقط یک‌بار در مجموعه تصادفی قرار می‌گیرد.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: saving ? null : save,
                    icon: saving
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.save_outlined),
                    label: Text(saving ? 'در حال ذخیره...' : 'ذخیره تنظیمات'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title, IconData icon, int selectedCount) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
          Text('$selectedCount انتخاب‌شده'),
        ],
      ),
    );
  }
}
