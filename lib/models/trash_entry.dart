import 'note.dart';

/// A reversible deletion record. Image files are deliberately left in place
/// while an entry is in the trash so restoring it never loses its attachments.
class TrashEntry {
  final String id;
  final DateTime deletedAt;
  final Note? note;
  final NoteFolder? folder;
  final List<Note> folderNotes;
  final bool folderWasPinned;
  final List<String> pinnedNoteIds;

  const TrashEntry({
    required this.id,
    required this.deletedAt,
    this.note,
    this.folder,
    this.folderNotes = const [],
    this.folderWasPinned = false,
    this.pinnedNoteIds = const [],
  }) : assert((note != null) != (folder != null));

  bool get isFolder => folder != null;
  int get noteCount => isFolder ? folderNotes.length : 1;

  Map<String, dynamic> toJson() => {
    'id': id,
    'deletedAt': deletedAt.toIso8601String(),
    'note': note?.toJson(),
    'folder': folder?.toJson(),
    'folderNotes': folderNotes.map((item) => item.toJson()).toList(),
    'folderWasPinned': folderWasPinned,
    'pinnedNoteIds': pinnedNoteIds,
  };

  factory TrashEntry.fromJson(Map<String, dynamic> json) {
    final rawNote = json['note'];
    final rawFolder = json['folder'];
    return TrashEntry(
      id: json['id'] as String,
      deletedAt: DateTime.parse(json['deletedAt'] as String),
      note: rawNote is Map
          ? Note.fromJson(Map<String, dynamic>.from(rawNote))
          : null,
      folder: rawFolder is Map
          ? NoteFolder.fromJson(Map<String, dynamic>.from(rawFolder))
          : null,
      folderNotes: (json['folderNotes'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Note.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
      folderWasPinned: json['folderWasPinned'] == true,
      pinnedNoteIds: List<String>.from(json['pinnedNoteIds'] ?? const []),
    );
  }
}
