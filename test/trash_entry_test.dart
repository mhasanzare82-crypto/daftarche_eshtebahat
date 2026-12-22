import 'package:flutter_test/flutter_test.dart';

import 'package:daftarche_eshtebahat/models/note.dart';
import 'package:daftarche_eshtebahat/models/trash_entry.dart';

void main() {
  group('TrashEntry serialization', () {
    test('preserves a deleted note and its pinned state', () {
      final note = Note(
        'note-1',
        'عنوان آزمایشی',
        '__quill_note_v1__[{"insert":"متن\n"}]',
        DateTime.utc(2026, 12, 22),
        const ['/app/notebook_images/photo.png'],
        0xFFEDE7F6,
        0xFF24212A,
        'Estedad',
        'folder-1',
        const ['/app/notebook_audio/voice.m4a'],
        '/app/notebook_images/background.png',
      );
      final entry = TrashEntry(
        id: 'trash-note-1',
        deletedAt: DateTime.utc(2026, 12, 22, 9),
        note: note,
        pinnedNoteIds: const ['note-1'],
      );

      final restored = TrashEntry.fromJson(entry.toJson());

      expect(restored.isFolder, isFalse);
      expect(restored.note!.toJson(), equals(note.toJson()));
      expect(restored.pinnedNoteIds, equals(['note-1']));
      expect(restored.deletedAt, entry.deletedAt);
    });

    test('preserves a deleted folder with all child notes and pin state', () {
      final folder = const NoteFolder('folder-1', 'موضوع آزمایشی');
      final note = Note(
        'note-1',
        'یادداشت داخل پوشه',
        'متن',
        DateTime.utc(2026, 12, 22),
        const ['/app/notebook_images/photo.png'],
        0xFFEDE7F6,
        0xFF24212A,
        'sans-serif',
        'folder-1',
      );
      final entry = TrashEntry(
        id: 'trash-folder-1',
        deletedAt: DateTime.utc(2026, 12, 22, 9),
        folder: folder,
        folderNotes: [note],
        folderWasPinned: true,
        pinnedNoteIds: const ['note-1'],
      );

      final restored = TrashEntry.fromJson(entry.toJson());

      expect(restored.isFolder, isTrue);
      expect(restored.folder!.toJson(), equals(folder.toJson()));
      expect(restored.folderNotes.single.toJson(), equals(note.toJson()));
      expect(restored.folderWasPinned, isTrue);
      expect(restored.pinnedNoteIds, equals(['note-1']));
    });
  });
}
