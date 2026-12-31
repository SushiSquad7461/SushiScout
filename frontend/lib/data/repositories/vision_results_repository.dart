import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/logger.dart';
import '../models/vision_results.dart';

/// The imported results of [eventKey], or null if there are none that this app can
/// read. They are an extra, so a problem here must not disturb the report.
Stream<VisionResults?> watchVisionResults(
  FirebaseFirestore firestore,
  String eventKey,
) => firestore
    .collection(VisionResults.collection)
    .doc(eventKey)
    .snapshots()
    .map((snapshot) {
      final text = snapshot.data()?['json'];
      if (text == null) return null;
      try {
        return VisionResults.parse(text as String);
      } catch (e, stackTrace) {
        Loggers.api.e(
          'Could not read the vision results',
          error: e,
          stackTrace: stackTrace,
        );
        return null;
      }
    });
