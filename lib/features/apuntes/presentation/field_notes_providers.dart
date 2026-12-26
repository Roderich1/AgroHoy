import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../data/field_note_photo_store.dart';
import '../data/field_notes_repository.dart';

final fieldNotesRepositoryProvider = Provider<FieldNotesRepository>((ref) {
  return FieldNotesRepository(ref.watch(appDatabaseProvider));
});

final fieldNotePhotoStoreProvider = Provider<FieldNotePhotoStore>((ref) {
  return FieldNotePhotoStore();
});

final pendingFieldNotesProvider = StreamProvider.autoDispose
    .family<List<ApunteCampo>, String>((ref, campaignId) {
      return ref
          .watch(fieldNotesRepositoryProvider)
          .watchPendingNotes(campaignId);
    });
