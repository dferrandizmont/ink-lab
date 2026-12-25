import 'custom_marker_codes.dart';
import 'model/custom_marker.dart';

// What an import of custom markers would do, before anything is written: one
// pure function for a pasted list, shared text, a file and QR images
// (docs/ideas/custom-markers.md §4.12 and §6.2), and the pure application of
// that preview to a catalogue, which the service writes in one journaled
// operation (§5.6).

/// What happens to one incoming record.
enum CustomImportStatus {
  /// A marker the catalogue does not have: it is created.
  newMarker,

  /// One of yours without colour: it takes the incoming colour.
  getsColor,

  /// One of yours with the same colour (or none incoming), and no new name.
  same,

  /// One of yours with another colour: yours is kept unless the person asks
  /// for the shared ones.
  differentColor,

  /// The same code came earlier in the list.
  repeated,

  /// One of yours with the same colour and a new, non-blank name.
  updatesName,

  /// The record cannot be read; see [CustomImportRow.reason].
  notRead,

  /// It would pass a limit of spec §5.2.
  noFit,
}

/// Why a record is [CustomImportStatus.notRead].
enum CustomImportReason {
  /// The code breaks the rules (see [CustomImportRow.codeProblem]).
  invalidCode,

  /// The code is too close to another one ([CustomImportRow.clashWith]),
  /// earlier in the list or in the catalogue.
  tooClose,

  /// A quoted field was never closed.
  openQuote,

  /// The code would pass 12 characters with the prefix.
  prefixTooLong,

  /// A strict record without a colour at its end.
  noColor,

  /// The record was joined with the title line.
  mergedTitle,
}

/// Where an import goes.
final class CustomImportTarget {
  /// A new set called [name].
  const CustomImportTarget.newSet(String this.name) : setId = null;

  /// The existing set [setId].
  const CustomImportTarget.existing(String this.setId) : name = null;

  /// The name asked for a new set; `null` for an existing set.
  final String? name;

  /// The existing set; `null` for a new set.
  final String? setId;

  bool get isNew => setId == null;
}

/// One incoming record and what the import does with it.
final class CustomImportRow {
  const CustomImportRow({
    required this.line,
    required this.status,
    this.reason,
    this.code,
    this.codeProblem,
    this.clashWith,
    this.hex,
    this.blender = false,
    this.existing,
    this.joinsTarget = false,
    this.otherSetIds = const <String>[],
  });

  /// The parsed record.
  final ParsedMarkerLine line;

  final CustomImportStatus status;

  /// For [CustomImportStatus.notRead].
  final CustomImportReason? reason;

  /// The code it imports as (prefix applied), when it has one.
  final String? code;

  /// For [CustomImportReason.invalidCode].
  final CustomCodeProblem? codeProblem;

  /// For [CustomImportReason.tooClose] and [CustomImportStatus.repeated]: the
  /// code it clashes with.
  final String? clashWith;

  /// The incoming colour, white for a blender; `null` when it brings none.
  final String? hex;

  /// Whether it comes as the colourless blender.
  final bool blender;

  /// The incoming name (never clears a name you have).
  String get name => line.name;

  /// Your marker with the same code, when there is one.
  final CustomMarker? existing;

  /// Whether the import adds it to the target set.
  final bool joinsTarget;

  /// The other sets of yours that already hold [existing] (not the target).
  final List<String> otherSetIds;

  /// Whether the import writes something for it or counts it as yours.
  bool get included => switch (status) {
    CustomImportStatus.newMarker ||
    CustomImportStatus.getsColor ||
    CustomImportStatus.same ||
    CustomImportStatus.differentColor ||
    CustomImportStatus.updatesName => true,
    CustomImportStatus.repeated ||
    CustomImportStatus.notRead ||
    CustomImportStatus.noFit => false,
  };

  /// Whether a non-blank incoming name replaces yours.
  bool get renames =>
      existing != null && name.isNotEmpty && name != existing!.name;

  /// Whether this row changes a marker that already exists.
  bool updatesExisting({required bool useSharedColors}) => switch (status) {
    CustomImportStatus.getsColor || CustomImportStatus.updatesName => true,
    CustomImportStatus.differentColor => useSharedColors,
    _ => false,
  };
}

/// What an import would do, computed against one catalogue snapshot.
final class CustomImportPreview {
  CustomImportPreview._({
    required this.catalogRevision,
    required this.target,
    required this.targetName,
    required this.prefix,
    required this.ownNew,
    required this.setLimitReached,
    required List<CustomImportRow> rows,
  }) : rows = List<CustomImportRow>.unmodifiable(rows);

  /// The revision of the catalogue it was computed on.
  final int catalogRevision;

  final CustomImportTarget target;

  /// For a new set: the name it gets (a taken name gets " (2)"). For an
  /// existing set: its name.
  final String targetName;

  /// The prefix put before every incoming code, or `null`.
  final String? prefix;

  /// Whether the new markers count as owned ("I own these markers").
  final bool ownNew;

  /// A new set was asked for and there are already [customMaxSets].
  final bool setLimitReached;

  /// One row per incoming record, in order.
  final List<CustomImportRow> rows;

  int _count(CustomImportStatus status) =>
      rows.where((CustomImportRow r) => r.status == status).length;

  /// Markers that do not exist yet.
  int get newCount => _count(CustomImportStatus.newMarker);

  /// Incoming markers that are already yours.
  int get yoursCount => rows
      .where(
        (CustomImportRow r) =>
            r.included && r.status != CustomImportStatus.newMarker,
      )
      .length;

  /// Records that could not be read.
  int get failedCount => _count(CustomImportStatus.notRead);

  int get repeatedCount => _count(CustomImportStatus.repeated);

  int get noFitCount => _count(CustomImportStatus.noFit);

  /// Markers whose colour differs from the shared one.
  int get differentCount => _count(CustomImportStatus.differentColor);

  /// Records that fit, in order: "Only the first {count} fit".
  int get fitCount => rows.where((CustomImportRow r) => r.included).length;

  /// Markers the import adds to the target set ("Add 64 markers"; for a new
  /// set, every marker it will hold: "Import 64 markers").
  int get addCount => rows.where((CustomImportRow r) => r.joinsTarget).length;

  /// For each other set of yours (in set order), how many incoming codes it
  /// already holds: "12 codes already exist in 'Studio 48'".
  Map<String, int> get sharedWithSets {
    final Map<String, int> counts = <String, int>{};
    for (final CustomImportRow row in rows) {
      if (!row.included) continue;
      for (final String id in row.otherSetIds) {
        counts[id] = (counts[id] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// Whether "Add a prefix instead" helps: codes are shared with other sets
  /// or too close to one of yours.
  bool get offersPrefix =>
      sharedWithSets.isNotEmpty ||
      rows.any(
        (CustomImportRow r) =>
            r.reason == CustomImportReason.tooClose && r.existing != null,
      );
}

/// The name a new set gets: [name] trimmed and cut to 40 scalars, with
/// " (2)", " (3)"… when a set of [catalog] already has it.
String freeCustomSetName(CustomCatalog catalog, String name) {
  final Set<String> taken = <String>{
    for (final CustomMarkerSet set in catalog.sets) set.name,
  };
  final String base = cutToScalars(name.trim(), customNameMaxLength).trim();
  if (!taken.contains(base)) return base;
  for (int n = 2; ; n++) {
    final String suffix = ' ($n)';
    final String cut = cutToScalars(
      base,
      customNameMaxLength - suffix.length,
    ).trim();
    final String candidate = '$cut$suffix';
    if (!taken.contains(candidate)) return candidate;
  }
}

/// Classifies every record of [lines] for an import into [target] of
/// [catalog] (spec §4.12): its status, and exactly which records fit the
/// limits of §5.2, in order.
///
/// [prefix] goes before every incoming code ("Add a prefix instead"); a code
/// that passes 12 characters with it is not read. [ownNew] marks the **new**
/// markers as owned; existing markers keep their ownership. Repeats and codes
/// too close to each other are found again on the codes with the prefix, so
/// the parser's own marks for them are not used.
CustomImportPreview previewCustomImport(
  CustomCatalog catalog,
  CustomImportTarget target,
  List<ParsedMarkerLine> lines, {
  String? prefix,
  bool ownNew = true,
}) {
  final CustomMarkerSet? targetSet = target.isNew
      ? null
      : catalog.setById(target.setId!);
  if (!target.isNew && targetSet == null) {
    throw ArgumentError.value(target.setId, 'target', 'No such set');
  }
  final String? cleanPrefix = (prefix == null || prefix.trim().isEmpty)
      ? null
      : prefix.trim().toUpperCase();
  final bool setLimitReached =
      target.isNew && catalog.sets.length >= customMaxSets;
  final Set<String> inTarget = <String>{...?targetSet?.codes};
  int targetSize = inTarget.length;
  int markerCount = catalog.markers.length;
  int memberships = catalog.membershipCount;
  final CustomCodeIndex seen = CustomCodeIndex();
  final List<CustomImportRow> rows = <CustomImportRow>[];

  for (final ParsedMarkerLine line in lines) {
    CustomImportRow notRead(
      CustomImportReason reason, {
      String? code,
      CustomCodeProblem? codeProblem,
      String? clashWith,
      CustomMarker? existing,
    }) => CustomImportRow(
      line: line,
      status: CustomImportStatus.notRead,
      reason: reason,
      code: code,
      codeProblem: codeProblem,
      clashWith: clashWith,
      existing: existing,
    );

    switch (line.problem) {
      case MarkerLineProblem.invalidCode:
        rows.add(
          notRead(
            CustomImportReason.invalidCode,
            codeProblem: line.codeProblem,
          ),
        );
        continue;
      case MarkerLineProblem.openQuote:
        rows.add(notRead(CustomImportReason.openQuote));
        continue;
      case MarkerLineProblem.mergedTitle:
        rows.add(notRead(CustomImportReason.mergedTitle));
        continue;
      case MarkerLineProblem.noColour:
        rows.add(notRead(CustomImportReason.noColor));
        continue;
      case MarkerLineProblem.repeated || MarkerLineProblem.tooClose || null:
        break;
    }
    final String? lineCode = line.code;
    if (lineCode == null) {
      rows.add(notRead(CustomImportReason.invalidCode));
      continue;
    }

    final String raw = cleanPrefix == null ? lineCode : '$cleanPrefix$lineCode';
    final CustomCodeProblem? problem = customCodeProblem(raw);
    if (problem != null) {
      rows.add(
        cleanPrefix != null && problem == CustomCodeProblem.tooLong
            ? notRead(CustomImportReason.prefixTooLong, code: raw)
            : notRead(
                CustomImportReason.invalidCode,
                code: raw,
                codeProblem: problem,
              ),
      );
      continue;
    }
    final String code = raw.toUpperCase();

    final String? earlier = seen.clash(code);
    if (earlier == code) {
      rows.add(
        CustomImportRow(
          line: line,
          status: CustomImportStatus.repeated,
          code: code,
          clashWith: earlier,
        ),
      );
      continue;
    }
    if (earlier != null) {
      rows.add(
        notRead(CustomImportReason.tooClose, code: code, clashWith: earlier),
      );
      continue;
    }
    seen.add(code);

    final CustomMarker? match = catalog.clash(code);
    if (match != null && match.code != code) {
      rows.add(
        notRead(
          CustomImportReason.tooClose,
          code: code,
          clashWith: match.code,
          existing: match,
        ),
      );
      continue;
    }

    final bool blender = line.blender;
    final String? hex = blender ? 'ffffff' : line.hex;
    final bool joins = !inTarget.contains(code);
    final bool needsMarker = match == null;
    final bool fits =
        !joins ||
        (!setLimitReached &&
            targetSize < customMaxMarkersPerSet &&
            memberships < customMaxMemberships &&
            (!needsMarker || markerCount < customMaxMarkers));
    final List<String> others = match == null
        ? const <String>[]
        : <String>[
            for (final CustomMarkerSet set in catalog.setsHolding(code))
              if (set.id != targetSet?.id) set.id,
          ];
    if (!fits) {
      rows.add(
        CustomImportRow(
          line: line,
          status: CustomImportStatus.noFit,
          code: code,
          hex: hex,
          blender: blender,
          existing: match,
          otherSetIds: others,
        ),
      );
      continue;
    }
    if (joins) {
      inTarget.add(code);
      targetSize++;
      memberships++;
      if (needsMarker) markerCount++;
    }
    rows.add(
      CustomImportRow(
        line: line,
        status: _statusFor(match, hex, blender, line.name),
        code: code,
        hex: hex,
        blender: blender,
        existing: match,
        joinsTarget: joins,
        otherSetIds: others,
      ),
    );
  }

  return CustomImportPreview._(
    catalogRevision: catalog.revision,
    target: target,
    targetName: targetSet?.name ?? freeCustomSetName(catalog, target.name!),
    prefix: cleanPrefix,
    ownNew: ownNew,
    setLimitReached: setLimitReached,
    rows: rows,
  );
}

/// The status of a record that fits. A colour change wins over a new name,
/// which is applied as well.
CustomImportStatus _statusFor(
  CustomMarker? existing,
  String? hex,
  bool blender,
  String name,
) {
  if (existing == null) return CustomImportStatus.newMarker;
  if (hex != null) {
    if (existing.hex == null) return CustomImportStatus.getsColor;
    if (existing.hex != hex || existing.blender != blender) {
      return CustomImportStatus.differentColor;
    }
  }
  if (name.isNotEmpty && name != existing.name) {
    return CustomImportStatus.updatesName;
  }
  return CustomImportStatus.same;
}

/// The catalogue after an import, and what the service must write besides.
final class CustomImportResult {
  const CustomImportResult({
    required this.catalog,
    required this.targetSetId,
    required this.addedCodes,
    required this.createdCodes,
    required this.ownershipToAdd,
    required this.previous,
  });

  /// The new snapshot (revision + 1).
  final CustomCatalog catalog;

  /// The set the markers went into (new or existing).
  final String targetSetId;

  /// Codes that joined the target set, in order.
  final List<String> addedCodes;

  /// Codes of the markers the import created.
  final List<String> createdCodes;

  /// Codes whose ownership intent became ownership: the service adds
  /// `custom:CODE` for each.
  final List<String> ownershipToAdd;

  /// Your markers as they were before the import changed them (colour or
  /// name), for Undo.
  final Map<String, CustomMarker> previous;
}

/// Applies [preview] to [catalog], the snapshot it was computed on.
///
/// New markers get fresh uids from [ids], the colour source [source]
/// (`imported` for shared sets) when they bring a colour, and the ownership
/// intent of [CustomImportPreview.ownNew] (ownership at once when they bring
/// a colour). Your markers without colour take the incoming one (a pending
/// intent becomes ownership); different colours are replaced only with
/// [useSharedColors], and their names with them; any other non-blank
/// incoming name replaces yours. Throws a
/// [StateError] when [catalog] is not the snapshot of the preview.
CustomImportResult applyCustomImport(
  CustomCatalog catalog,
  CustomImportPreview preview, {
  required bool useSharedColors,
  required int nowEpochMs,
  required CustomIdSource ids,
  CustomColorSource source = CustomColorSource.imported,
}) {
  if (catalog.revision != preview.catalogRevision) {
    throw StateError('The catalogue changed since the preview');
  }
  final Map<String, CustomMarker> markers = <String, CustomMarker>{
    ...catalog.markers,
  };
  final Set<String> uids = <String>{
    for (final CustomMarker m in markers.values) m.uid,
  };
  final List<String> added = <String>[];
  final List<String> created = <String>[];
  final List<String> owned = <String>[];
  final Map<String, CustomMarker> previous = <String, CustomMarker>{};

  for (final CustomImportRow row in preview.rows) {
    if (!row.included) continue;
    final String code = row.code!;
    final CustomMarker? existing = row.existing;
    if (existing == null) {
      final String uid = ids.markerUid(uids);
      uids.add(uid);
      final String? hex = row.hex;
      markers[code] = CustomMarker(
        uid: uid,
        code: code,
        name: row.name,
        hex: hex,
        source: hex == null ? null : source,
        blender: row.blender,
        ownPending: preview.ownNew && hex == null,
        updatedAtEpochMs: nowEpochMs,
      );
      created.add(code);
      if (preview.ownNew && hex != null) owned.add(code);
    } else if (row.updatesExisting(useSharedColors: useSharedColors)) {
      CustomMarker next = existing;
      final bool recolor =
          row.status == CustomImportStatus.getsColor ||
          row.status == CustomImportStatus.differentColor;
      if (recolor) {
        final CustomColoring coloring = colorCustomMarker(
          next,
          row.hex!,
          source,
          blender: row.blender,
          atEpochMs: nowEpochMs,
        );
        next = coloring.marker;
        if (coloring.takesOwnership) owned.add(code);
      }
      if (row.renames) {
        next = next.copyWith(name: row.name, updatedAtEpochMs: nowEpochMs);
      }
      if (!identical(next, existing)) {
        previous[code] = existing;
        markers[code] = next;
      }
    }
    if (row.joinsTarget) added.add(code);
  }

  final List<CustomMarkerSet> sets = <CustomMarkerSet>[...catalog.sets];
  final String targetId;
  if (preview.target.isNew) {
    targetId = ids.setId(<String>{for (final CustomMarkerSet s in sets) s.id});
    sets.add(
      CustomMarkerSet(
        id: targetId,
        name: preview.targetName,
        codes: added,
        createdAtEpochMs: nowEpochMs,
      ),
    );
  } else {
    targetId = preview.target.setId!;
    final int i = sets.indexWhere((CustomMarkerSet s) => s.id == targetId);
    sets[i] = sets[i].copyWith(codes: <String>[...sets[i].codes, ...added]);
  }

  return CustomImportResult(
    catalog: CustomCatalog(
      revision: catalog.revision + 1,
      sets: sets,
      markers: markers,
    ),
    targetSetId: targetId,
    addedCodes: List<String>.unmodifiable(added),
    createdCodes: List<String>.unmodifiable(created),
    ownershipToAdd: List<String>.unmodifiable(owned),
    previous: Map<String, CustomMarker>.unmodifiable(previous),
  );
}
