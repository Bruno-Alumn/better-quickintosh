"""Reviewed, bounded cleanup of rebuildable user data. Never permanently delete."""
import hashlib
import json
import os
from pathlib import Path
import secrets
import stat
import subprocess
import time


class CleanupOperations:
    def cleanup_roots(self):
        home = Path.home().resolve()
        result = {}
        for scope, value in (
            ('cache', os.environ.get('XDG_CACHE_HOME', str(home / '.cache'))),
            ('logs', str(Path(os.environ.get('XDG_STATE_HOME', str(home / '.local/state'))) / 'logs')),
        ):
            path = Path(value)
            # Do not follow redirected or symlinked roots, including ancestors.
            if not path.is_absolute() or not path.is_relative_to(home) or path == home:
                continue
            if any(part.is_symlink() for part in [path, *path.parents] if part.is_relative_to(home)):
                continue
            if path.is_dir():
                result[scope] = path
        return result

    def cleanup_kept(self, path):
        """The shell's own folders: pinned clips, the backgrounds in use and recordings that were cut off are in them."""
        return path.name in ('quickshell', 'quickintosh') and path.parent == self.cleanup_roots().get('cache')

    def cleanup_projects(self, values):
        """Only explicitly chosen, recognizable local projects; no recursive search."""
        if not isinstance(values, list) or len(values) > 8 or any(not isinstance(v, str) for v in values):
            raise ValueError('Choose up to eight project folders')
        from urllib.parse import urlsplit, unquote
        home = Path.home().resolve()
        projects = {}
        for value in values:
            if value.startswith('file:'):
                uri = urlsplit(value)
                if uri.netloc not in ('', 'localhost') or uri.query or uri.fragment:
                    raise ValueError('Choose a local project folder')
                value = unquote(uri.path)
            path = Path(value).expanduser()
            if not path.is_absolute() or '..' in path.parts or path == home or not path.is_relative_to(home):
                raise ValueError('Choose a project inside your home folder')
            relative = path.relative_to(home)
            if relative.parts[0] in ('.config', '.cache', '.local', '.ssh', '.gnupg'):
                raise ValueError('Private application folders are not project cleanup locations')
            if not path.is_dir() or any(p.is_symlink() for p in [path, *path.parents] if p.is_relative_to(home)):
                raise ValueError('Project folders must not contain redirected ancestors')
            # These are conventional generated outputs, never source/dist guesses.
            specifications = {
                'Cargo.toml': ('target',),
                'package.json': ('.next', '.nuxt', '.svelte-kit', '.parcel-cache'),
                'pyproject.toml': ('.pytest_cache', '.mypy_cache', '.ruff_cache', '__pycache__'),
                'CMakeLists.txt': ('build',),
            }
            outputs = []
            recognized = False
            for marker, names in specifications.items():
                manifest = path / marker
                if not manifest.is_file() or manifest.is_symlink():
                    continue
                recognized = True
                for name in names:
                    output = path / name
                    if marker == 'CMakeLists.txt':
                        cache = output / 'CMakeCache.txt'
                        if not cache.is_file() or cache.is_symlink():
                            continue
                    if output.is_dir() and not output.is_symlink():
                        outputs.append(output)
            if not recognized:
                raise ValueError('Choose a Cargo, Node, Python or CMake project folder')
            projects[str(path)] = outputs
        return projects

    def cleanup_snapshot(self, path, deadline):
        """A complete metadata inventory, or no eligible item at all."""
        digest = hashlib.sha256()
        size = 0
        count = 0
        newest = 0
        stack = [path]
        while stack:
            current = stack.pop()
            info = current.lstat()
            if stat.S_ISLNK(info.st_mode) or not (stat.S_ISREG(info.st_mode) or stat.S_ISDIR(info.st_mode)):
                raise ValueError('Linked or special files are not eligible for cleanup')
            count += 1
            # A model or an index is read every day and never written again. Folders are read by this very look.
            newest = max(newest, info.st_mtime, info.st_atime if stat.S_ISREG(info.st_mode) else 0)
            if count > 20000 or time.monotonic() > deadline:
                raise ValueError('Directory is too large to review in this pass')
            digest.update(json.dumps([str(current.relative_to(path)), info.st_dev, info.st_ino,
                                      info.st_mode, info.st_size, info.st_mtime_ns, info.st_ctime_ns]).encode())
            if stat.S_ISDIR(info.st_mode):
                with os.scandir(current) as entries:
                    for entry in entries:
                        stack.append(Path(entry.path))
                        if len(stack) + count > 20000:
                            raise ValueError('Directory is too large to review in this pass')
                stack.sort(reverse=True)
            else:
                size += info.st_size
        return dict(size=size, revision=digest.hexdigest(), files=count, newest=newest)

    def cleanup_schedule(self, event):
        target = self.root / 'cleanup-schedule.json'
        if 'enabled' not in event:
            try:
                state = json.loads(target.read_text())
            except (OSError, ValueError):
                state = dict(enabled=False, paths=[], next=0)
            return dict(type='cleanupSchedule', **state)
        if event['enabled'] is not True:
            state = dict(enabled=False, paths=[], next=0)
        else:
            if event.get('confirmed') is not True:
                raise ValueError('Confirm scheduled cleanup of reviewed locations')
            review = json.loads((self.root / 'cleanup-review.json').read_text())
            if event.get('token') != review['token'] or not 0 <= time.time()-review['created'] <= 900:
                raise ValueError('Review locations again before scheduling')
            known = {row['path']: row for row in review['items']}
            paths = event.get('paths', [])
            if not isinstance(paths, list) or not paths or len(paths)>256:
                raise ValueError('Select reviewed locations')
            roots = self.cleanup_roots()
            approvals = []
            for value in dict.fromkeys(paths):
                row = known.get(value)
                path = Path(value)
                if not row or path.parent != roots.get(row['scope']) or path.is_symlink():
                    raise ValueError('Choose reviewed cache or log locations')
                info = path.lstat()
                approvals.append(dict(path=value, scope=row['scope'], device=info.st_dev, inode=info.st_ino))
            state = dict(enabled=True, paths=approvals, next=time.time()+7*86400)
        self.root.mkdir(parents=True, exist_ok=True, mode=0o700)
        import tempfile
        fd, temporary = tempfile.mkstemp(dir=self.root, prefix='.cleanup-schedule-')
        try:
            with os.fdopen(fd, 'w') as stream:json.dump(state, stream)
            Path(temporary).replace(target)
        finally:Path(temporary).unlink(missing_ok=True)
        return dict(type='cleanupSchedule', **state)

    def cleanup_tick(self, now=None):
        now = time.time() if now is None else now
        state = self.cleanup_schedule({})
        if not state['enabled'] or now < state['next']:
            return state
        roots = self.cleanup_roots()
        moved, skipped, failed = [], [], []
        for row in state['paths']:
            path = Path(row['path'])
            try:
                if path.parent != roots.get(row['scope']) or self.cleanup_kept(path):raise ValueError('Root changed')
                info = path.lstat()
                if (info.st_dev, info.st_ino) != (row['device'], row['inode']):raise ValueError('Location replaced')
                snapshot = self.cleanup_snapshot(path, time.monotonic()+2)
                if snapshot['newest'] > now-7*86400:raise ValueError('Recently used')
                subprocess.run(['gio','trash','--',str(path)],capture_output=True,check=True,timeout=20)
                moved.append(str(path))
            except (OSError, ValueError):skipped.append(str(path))
            except subprocess.SubprocessError:failed.append(str(path))
        # Keep only reviewed locations not yet moved; never include new folders.
        state['paths'] = [row for row in state['paths'] if row['path'] not in moved]
        state.update(next=now+7*86400, last=dict(at=now,moved=moved,skipped=skipped,failed=failed))
        state.pop('type', None)
        target = self.root/'cleanup-schedule.json'
        import tempfile
        fd, temporary = tempfile.mkstemp(dir=self.root, prefix='.cleanup-schedule-')
        try:
            with os.fdopen(fd,'w') as stream:json.dump(state,stream)
            Path(temporary).replace(target)
        finally:Path(temporary).unlink(missing_ok=True)
        return dict(type='cleanupSchedule', **state)

    def cleanup_review(self, event):
        scopes = event.get('scopes', ['cache', 'logs'])
        if not isinstance(scopes, list) or any(scope not in ('cache', 'logs') for scope in scopes):
            raise ValueError('Choose caches or logs')
        projects = self.cleanup_projects(event.get('projects', []))
        rows = []
        skipped = 0
        deadline = time.monotonic() + 4
        for project, outputs in projects.items():
            for path in outputs:
                try:
                    snapshot = self.cleanup_snapshot(path, deadline)
                except (OSError, ValueError):
                    skipped += 1
                    continue
                rows.append(dict(path=str(path), scope='project', project=project, **snapshot))
        for scope, root in self.cleanup_roots().items():
            if scope not in scopes:
                continue
            with os.scandir(root) as entries:
                for entry in entries:
                    if len(rows) + skipped >= 256 or time.monotonic() > deadline:
                        skipped += 1
                        break
                    path = Path(entry.path)
                    if self.cleanup_kept(path):
                        continue
                    try:
                        snapshot = self.cleanup_snapshot(path, deadline)
                    except (OSError, ValueError):
                        skipped += 1
                        continue
                    rows.append(dict(path=str(path), scope=scope, **snapshot))
        token = secrets.token_hex(24)
        self.root.mkdir(parents=True, exist_ok=True, mode=0o700)
        record = dict(token=token, created=time.time(), items=rows, projects=list(projects))
        target = self.root / 'cleanup-review.json'
        # Shared across the review and apply worker processes, private and atomic.
        import tempfile
        fd, temporary = tempfile.mkstemp(dir=self.root, prefix='.cleanup-review-')
        try:
            with os.fdopen(fd, 'w') as stream:
                json.dump(record, stream)
            Path(temporary).replace(target)
        finally:
            Path(temporary).unlink(missing_ok=True)
        return dict(type='cleanupReview', token=token, items=rows, skipped=skipped, projects=list(projects))

    def cleanup_apply(self, event):
        if event.get('confirmed') is not True:
            raise ValueError('Review and confirm the selected items first')
        target = self.root / 'cleanup-review.json'
        record = json.loads(target.read_text())
        if not secrets.compare_digest(str(event.get('token', '')), str(record['token'])):
            raise ValueError('This cleanup review is no longer current')
        if not 0 <= time.time() - record['created'] <= 900:
            raise ValueError('Review these files again before cleaning')
        paths = event.get('paths', [])
        if not isinstance(paths, list) or not paths or len(paths) > 256 or any(not isinstance(p, str) for p in paths):
            raise ValueError('Choose reviewed items')
        known = {row['path']: row for row in record['items']}
        roots = self.cleanup_roots()
        project_paths = {str(path) for outputs in self.cleanup_projects(record.get('projects', [])).values() for path in outputs}
        deadline = time.monotonic() + 5
        selected = []
        changed = []
        # Validate the entire selection before moving the first item. What an app wrote to since stays, and only that.
        for value in dict.fromkeys(paths):
            row = known.get(value)
            path = Path(value)
            project = row and row['scope'] == 'project'
            allowed = value in project_paths and str(path.parent) == row.get('project') if project else row and path.parent == roots.get(row['scope'])
            if not allowed:
                raise ValueError('Choose files from the current cleanup review')
            try:
                same = self.cleanup_snapshot(path, deadline)['revision'] == row['revision']
            except (OSError, ValueError):
                same = False
            (selected if same else changed).append(value)
        if not selected:
            raise ValueError('Files changed since review; refresh before cleaning')
        target.unlink()  # Consume approval even if a later filesystem operation fails.
        moved = []
        errors = []
        for value in selected:
            try:
                subprocess.run(['gio', 'trash', '--', value], capture_output=True,
                               check=True, timeout=20)
                moved.append(value)
            except (OSError, subprocess.SubprocessError):
                errors.append(value)
        return dict(type='cleanupDone', moved=moved, failed=errors + changed)
