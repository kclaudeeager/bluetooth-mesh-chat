# Hotfix — Relative File Paths (recover files broken by iOS container-path shifts)

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:subagent-driven-development. Steps use `- [ ]` checkboxes.

**Goal:** Stop persisting absolute file paths (which embed the iOS app-container UUID and go stale across app updates/reinstalls), and re-root any stored path onto the *current* container at read time — which also **recovers already-broken received files** (they still exist on disk under the new prefix; only the DB pointer was stale).

**Root cause (confirmed):** `FileStorage.saveBytes` returns an absolute path (`file_storage.dart:59`); `onFileReceived` (`providers.dart:594-596`) and `ChatService.sendFileDm`'s outgoing copy store it verbatim; every read site (`file_card.dart:198,249,276`, `voice_message_bubble.dart:111`, `view_once_bubble.dart:100`) uses it verbatim. On iOS the `/var/mobile/Containers/Data/Application/<UUID>/Documents` prefix changes across updates, so previously-stored absolute paths point nowhere.

**Architecture:** `FileStorage` stores/returns a **relative** path (`received/<id>_name`) and gains `resolve(stored)` that returns an absolute path under the *current* `baseDir` by keying off the `received/` segment — so it normalizes BOTH new relative paths AND legacy absolute paths (re-rooting the latter onto today's container). All read sites resolve through it. No schema change; no migration pass needed (resolve handles legacy rows in place).

**Tech Stack:** Flutter/Dart, drift, Riverpod. Branch: `fix/relative-file-paths` (off `main`).

## Global Constraints
- `flutter analyze` clean; full `flutter test` green (baseline 506) after every task; ONE test runner at a time (exit 144 ⇒ kill stray flutter_tester).
- Project root. Commit per task, `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`.
- Do NOT change the `received/` on-disk layout or `pathFor`'s disk semantics (janitor sweep depends on it). Only change what gets STORED (relative) and add resolution at read.
- Widget tests: no real plugins; use temp dirs + `Fake*`.

---

### Task 1: FileStorage stores relative + `resolve()` re-roots legacy absolute

**Files:** `lib/data/file_storage.dart`; `test/data/file_storage_test.dart`.

**Interfaces (produces):**
- `String relativePathFor({required String id, required String name})` → `received/<id>_<sanitized>` (no baseDir; the STORED form; single source of truth reused by the disk path).
- `pathFor({id, name})` stays ABSOLUTE (current baseDir) — unchanged signature/behavior (janitor sweep uses it live, always current, never stale).
- `save`/`saveBytes` now RETURN `relativePathFor(...)` (relative), while still WRITING to the absolute `pathFor(...)`. (Callers store the return value → now relative.)
- `String resolve(String stored)` → absolute under the CURRENT `baseDir`:
  - find the last `received${sep}` segment in `stored`; if present, return `baseDir.path + sep + received/<tail>` (re-roots legacy absolute AND resolves new relative);
  - if `stored` is already relative (starts with `received${sep}`), same result;
  - if no `received/` segment found, fall back to `baseDir.path + sep + stored`.
  Pure string logic; no disk touch.

- [ ] **Step 1: Failing tests**

```dart
  test('saveBytes stores a RELATIVE path but writes to the absolute location',
      () async {
    final dir = Directory.systemTemp.createTempSync('fs_rel');
    addTearDown(() => dir.deleteSync(recursive: true));
    final fs = FileStorage(dir);

    final stored = await fs.saveBytes(
        id: 'aa', name: 'p.jpg', bytes: Uint8List.fromList([1, 2, 3]));

    // Stored value is relative (no absolute/base prefix) so it survives a
    // container move.
    expect(stored, 'received${Platform.pathSeparator}aa_p.jpg');
    expect(stored.startsWith(dir.path), isFalse);
    // But the bytes are really on disk at the resolved absolute path.
    expect(File(fs.resolve(stored)).readAsBytesSync(), [1, 2, 3]);
  });

  test('resolve re-roots a LEGACY ABSOLUTE path from an old container onto '
      'the current baseDir (recovers files broken by an iOS update)', () {
    final dir = Directory.systemTemp.createTempSync('fs_reroot');
    addTearDown(() => dir.deleteSync(recursive: true));
    final fs = FileStorage(dir);

    // A path stored by a PREVIOUS install (different container UUID).
    final sep = Platform.pathSeparator;
    final legacy =
        '${sep}var${sep}mobile${sep}Containers${sep}Data${sep}Application'
        '${sep}OLD-UUID${sep}Documents${sep}received${sep}aa_p.jpg';

    // Re-rooted under the CURRENT baseDir, same received/<name> tail.
    expect(fs.resolve(legacy), '${dir.path}${sep}received${sep}aa_p.jpg');
  });

  test('resolve leaves a new relative path under the current baseDir', () {
    final dir = Directory.systemTemp.createTempSync('fs_relresolve');
    addTearDown(() => dir.deleteSync(recursive: true));
    final fs = FileStorage(dir);
    final sep = Platform.pathSeparator;
    expect(fs.resolve('received${sep}aa_p.jpg'),
        '${dir.path}${sep}received${sep}aa_p.jpg');
  });
```

- [ ] **Step 2: RED** — `flutter test test/data/file_storage_test.dart`.

- [ ] **Step 3: Implement** per Interfaces. Keep `receivedBytesUsed`/`clearReceived` as-is (they operate on the dir). Update existing `file_storage_test.dart` tests that asserted `saveBytes` returns an absolute path (there are pathFor/saveBytes-equality tests from F5-T4 — update them: `saveBytes` returns relative now; add `resolve(saveBytes(...))` for the absolute equality where needed). Doc-comment the container-shift rationale.

- [ ] **Step 4: GREEN + full suite + analyze + commit.**

```bash
git add lib/data/file_storage.dart test/data/file_storage_test.dart
git commit -m "fix(files): store relative paths + resolve() that re-roots legacy absolute paths

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: Resolve at every read site + janitor; add `fileStorageProvider`

**Files:** `lib/app/providers.dart` (new `fileStorageProvider`), `lib/data/view_once_janitor.dart`, `lib/ui/chat/file_card.dart`, `lib/ui/chat/voice_message_bubble.dart`, `lib/ui/chat/view_once_bubble.dart`; tests in the corresponding `test/ui/*` + `test/data/view_once_janitor_test.dart`.

**Interfaces:**
- `fileStorageProvider` — `FutureProvider<FileStorage>` projecting `chatSystemProvider` (mirror `fileRepositoryProvider`'s existing pattern). Widgets read `ref.watch(fileStorageProvider).valueOrNull`; if null (chat system not up yet — transient), fall back to the existing placeholder/icon (a file with a localPath implies the system is already up, so this is effectively always ready).
- Read sites resolve `row.localPath` through the resolved `FileStorage`:
  - `file_card.dart`: thumbnail `Image.file(File(fs.resolve(localPath)))`; share `XFile(fs.resolve(row.localPath!))`; MediaViewer push `path: fs.resolve(localPath)`.
  - `voice_message_bubble.dart`: `_Player(path: fs.resolve(row.localPath!))` (or resolve before `voicePlayer.play`).
  - `view_once_bubble.dart`: `path = fs.resolve(row.localPath!)`; pass resolved path to MediaViewer; `janitor.consume(row.id, localPath: <stored>)` — janitor resolves internally (below).
- `ViewOnceJanitor.consume(id, {String? localPath})` resolves `localPath` via its `FileStorage` before deleting (it already holds a `FileStorage`). `sweep`'s orphan branch already uses `pathFor` (absolute current) — unchanged.

- [ ] **Step 1: Failing tests**
  - Widget (file_card): a completed image row whose `localPath` is a LEGACY-ABSOLUTE string from a bogus old container, with the real bytes present under `resolve()`'s target (temp `received/<id>_name`); assert the thumbnail renders (no errorBuilder icon) — i.e. resolve found it. Override `fileStorageProvider` with a `FileStorage(tempDir)`.
  - Widget (view_once): tapping the stub opens the viewer with the RESOLVED path (assert `media-viewer-image` renders from the temp file), and on pop `janitor.consume` was called and the file (resolved) is gone.
  - Janitor: `consume(id, localPath: <legacy-absolute>)` deletes the file at the RESOLVED current path (fabricate the file under the current temp baseDir; pass a legacy-absolute localPath; assert deleted).
  - Confirm the pre-existing read-path tests still pass (they used relative/temp paths that resolve to themselves).

- [ ] **Step 2: RED.** — **Step 3: Implement.** — **Step 4: GREEN + full suite + analyze + commit.**

```bash
git add lib/app/providers.dart lib/data/view_once_janitor.dart lib/ui/chat/ test/
git commit -m "fix(files): resolve stored paths at all read sites + janitor (recovers legacy files)

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Verify + device-recovery check

- [ ] `flutter analyze && flutter test` (full gate) + `flutter build ios --no-codesign 2>&1 | tail -3`.
- [ ] Whole-fix review (spec + the recovery guarantee: a legacy-absolute row resolves onto the current container and opens).
- [ ] Report; the user device-tests that PREVIOUSLY-broken files now open (the recovery), and newly-sent files still open.
