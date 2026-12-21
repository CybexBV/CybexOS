"""Immediate retention policy and protected Btrfs snapshot + ESP blob cleanup for Arch Linux."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import shutil
import time
from typing import Any
import uuid

from ... import maintenance as shared_maintenance
from ...common import Failure, Runner, atomic, locked, read, syncdir
from . import boot as arch_boot
from . import btrfs

POLICY_FILE = 'maintenance-policy.json'
PINS_FILE = 'maintenance-pins.json'
STATUS_FILE = 'maintenance-status.json'
PREVIEW_FILE = 'maintenance-preview.json'
PENDING_FILE = 'maintenance-pending.json'


def load_policy(state: str | Path) -> dict[str, Any]:
    """Read immediate Arch retention policy (`/var/lib/cybexos/maintenance-policy.json`)."""
    raw = read(Path(state) / POLICY_FILE, shared_maintenance.DEFAULT_POLICY)
    try:
        return shared_maintenance.policy(raw)
    except Failure:
        return dict(shared_maintenance.DEFAULT_POLICY)


def _disk_space(path: str | Path, *, min_low_bytes: int = 10 * 1024**3) -> dict[str, Any]:
    try:
        st = os.statvfs(str(path))
        total = int(st.f_blocks * st.f_frsize)
        avail = int(st.f_bavail * st.f_frsize)
        return {
            'total': total,
            'available': avail,
            'low': avail < max(min_low_bytes, total // 10),
        }
    except OSError:
        return {'total': 0, 'available': 0, 'low': False}


class ArchMaintenance:
    """Safe snapshot & ESP blob maintenance serialized with Arch deployments."""

    def __init__(
        self,
        *,
        state: str | Path = Path('/var/lib/cybexos'),
        roots_dir: str | Path | None = None,
        live_root: str | Path = Path('/'),
        efi_dir: str | Path = Path('/efi'),
        run: Any = None,
        active_root_fn: Any = None,
        now: Any = time.time,
        request_id: str | None = None,
        check_grub_script: bool = True,
        grub_script_check: str | None = None,
    ) -> None:
        self.state = Path(state)
        self._roots_dir_arg = Path(roots_dir) if roots_dir is not None else None
        self.roots_dir = self._roots_dir_arg or btrfs.DEFAULT_ROOTS_DIR
        self.live_root = Path(live_root)
        self.efi_dir = Path(efi_dir)
        self.run = run or Runner()
        self._active_root_fn = active_root_fn
        self.now = now
        self.request_id = request_id
        self.check_grub_script = check_grub_script
        self.grub_script_check = grub_script_check

        self.status_path = self.state / 'status.json'
        self.pending_deploy_path = self.state / 'pending.json'
        self.pending_path = self.state / PENDING_FILE
        self.state.mkdir(parents=True, exist_ok=True)
        (self.state / 'transactions').mkdir(exist_ok=True, mode=0o700)

    def _roots_context(self):
        return btrfs.toplevel_roots(
            self._roots_dir_arg, live_root=self.live_root, run=self.run,
        )

    def _active_root_id(self) -> str:
        if self._active_root_fn is not None:
            return btrfs.valid_root_id(str(self._active_root_fn()))
        return btrfs.active_root_id(run=self.run)

    def _publish(self, **values: Any) -> dict[str, Any]:
        previous = read(self.state / STATUS_FILE, {}) or {}
        record = previous | values | {
            'updatedAt': int(self.now()),
            'requestId': self.request_id,
        }
        atomic(self.state / STATUS_FILE, record, 0o644)
        return record

    def _guard_deploy_state(self) -> None:
        if self.pending_deploy_path.exists() or self.pending_deploy_path.is_symlink():
            raise Failure('Finish or recover the current deployment before storage cleanup.')
        journal_path = self.state / 'arch-boot-journal.json'
        if journal_path.exists() or journal_path.is_symlink():
            raise Failure('Finish or recover the current deployment before storage cleanup.')
        if self.status_path.exists() or self.status_path.is_symlink():
            try:
                deploy_status = read(self.status_path)
            except (Failure, OSError) as error:
                raise Failure(
                    'Finish or recover the current deployment before storage cleanup.'
                ) from error
            if not isinstance(deploy_status, dict):
                raise Failure('Finish or recover the current deployment before storage cleanup.')
            if deploy_status.get('state') in (
                'discovering', 'building', 'validating', 'activating', 'recovering', 'firmware',
                'awaiting-boot', 'awaiting-login', 'recovery-failed',
            ):
                raise Failure('Finish or recover the current deployment before storage cleanup.')

    def _guard(self) -> None:
        self._guard_deploy_state()
        if self.pending_path.exists():
            raise Failure('An interrupted storage cleanup awaits recovery.')

    def _live_boot_protected_ids(self) -> set[str]:
        """Collect snapshot IDs currently referenced by live `grubenv`, boot journal, or `pending.json`."""
        protected: set[str] = set()
        if self.pending_deploy_path.exists():
            try:
                pending_deploy = read(self.pending_deploy_path, {}) or {}
            except (Failure, OSError):
                pending_deploy = {}
            if isinstance(pending_deploy, dict):
                for key in ('snapshotId', 'previousSnapshotId', 'targetSnapshotId'):
                    val = pending_deploy.get(key)
                    if isinstance(val, str) and btrfs.ROOT_ID_RE.fullmatch(val):
                        protected.add(val)
        journal_path = self.state / 'arch-boot-journal.json'
        if journal_path.exists():
            try:
                journal = read(journal_path, {}) or {}
            except (Failure, OSError):
                journal = {}
            if isinstance(journal, dict):
                for key in ('candidate', 'previous'):
                    val = journal.get(key)
                    if isinstance(val, str) and btrfs.ROOT_ID_RE.fullmatch(val):
                        protected.add(val)
        boot_state = arch_boot.read_boot_state(self.efi_dir)
        for key in ('savedEntry', 'nextEntry'):
            entry = boot_state.get(key) or ''
            if isinstance(entry, str) and arch_boot.ENTRY_PREFIX in entry:
                snap_id = entry.split(arch_boot.ENTRY_PREFIX, 1)[1].strip()
                if btrfs.ROOT_ID_RE.fullmatch(snap_id):
                    protected.add(snap_id)
        return protected

    def status(self) -> dict[str, Any]:
        """Return public maintenance status matching NixOS's `maintenance.public_status()` shape."""
        effective = load_policy(self.state)
        saved = read(self.state / STATUS_FILE, {}) or {}
        return {
            'schema': 1,
            'state': 'idle',
            **saved,
            'policy': effective,
            'desiredPolicy': effective,
            'configurationError': '',
            'configurationChanged': False,
            'space': _disk_space(self.live_root),
            'efiSpace': _disk_space(self.efi_dir, min_low_bytes=128 * 1024**2),
            'recoveryPending': self.pending_path.exists(),
        }

    def update_policy(self, payload: dict[str, Any]) -> dict[str, Any]:
        """Immediately update Arch retention policy in `maintenance-policy.json`."""
        if not isinstance(payload, dict) or set(payload) != {'previous', 'policy'}:
            raise Failure('Invalid cleanup policy request.')
        with locked(self.state / 'operation.lock'):
            current = load_policy(self.state)
            if shared_maintenance.policy(payload['previous']) != current:
                raise Failure('Cleanup preferences changed. Refresh before updating again.')
            updated = shared_maintenance.policy(payload['policy'])
            atomic(self.state / POLICY_FILE, updated, 0o644)
            self._publish(state='idle', policy=updated, error='', reviewToken=None)
            return {'policy': updated, 'applied': True}

    def _collect_protection_state(
        self,
        *,
        active_id: str,
        now_ts: int,
    ) -> dict[str, Any]:
        """Compute full live protected snapshot state from current policy, pins, boot & transactions."""
        chosen = load_policy(self.state)
        pins = read(self.state / PINS_FILE, [])
        if not isinstance(pins, list) or any(
            not isinstance(p, str) or not shared_maintenance.ID.fullmatch(p) for p in pins
        ):
            raise Failure('Recovery pins are unreadable. Cleanup refused.')
        pin_set = set(pins)
        cutoff = now_ts - chosen['keepDays'] * 86400

        records: list[dict[str, Any]] = []
        aborted_intents: list[dict[str, Any]] = []
        all_tx_snapshots: set[str] = set()
        all_tx_base_snapshots: set[str] = set()
        retired_tx_snapshots: set[str] = set()
        tx_root = self.state / 'transactions'
        for tx_dir in sorted(tx_root.iterdir()):
            if not tx_dir.is_dir() or tx_dir.is_symlink():
                continue
            is_retired = (tx_dir / 'retired.json').exists()
            record = read(tx_dir / 'deployment.json')
            if isinstance(record, dict):
                if record.get('scope') == 'firmware':
                    continue
                snap_id = record.get('snapshotId')
                if not isinstance(snap_id, str):
                    continue
                all_tx_snapshots.add(snap_id)
                if is_retired:
                    retired_tx_snapshots.add(snap_id)
                base_snap = record.get('baseSnapshotId')
                if isinstance(base_snap, str):
                    all_tx_base_snapshots.add(base_snap)
                ended = shared_maintenance.Maintenance.ended(tx_dir)
                if ended is None and record.get('outcome') == 'superseded':
                    rec_ended = record.get('endedAt')
                    if isinstance(rec_ended, (int, float)) and not isinstance(rec_ended, bool):
                        ended = int(rec_ended)
                    else:
                        rec_created = record.get('createdAt')
                        ended = (
                            int(rec_created)
                            if isinstance(rec_created, (int, float))
                            and not isinstance(rec_created, bool)
                            else int(tx_dir.stat().st_mtime)
                        )
                records.append(record | {
                    'good': (tx_dir / 'good.json').exists(),
                    'failed': (tx_dir / 'failed.json').exists(),
                    'retired': is_retired,
                    'ended': ended,
                })
                continue
            intent = read(tx_dir / 'intent.json')
            if isinstance(intent, dict):
                snap_id = intent.get('snapshotId')
                base_snap = intent.get('baseSnapshotId')
                if isinstance(base_snap, str):
                    all_tx_base_snapshots.add(base_snap)
                if isinstance(snap_id, str):
                    all_tx_snapshots.add(snap_id)
                    if is_retired:
                        retired_tx_snapshots.add(snap_id)
                if isinstance(snap_id, str) and not is_retired:
                    ended = shared_maintenance.Maintenance.ended(tx_dir)
                    if ended is None:
                        created = intent.get('createdAt')
                        ended = (
                            int(created)
                            if isinstance(created, (int, float)) and not isinstance(created, bool)
                            else int(tx_dir.stat().st_mtime)
                        )
                    aborted_intents.append({
                        'id': tx_dir.name,
                        'snapshotId': snap_id,
                        'baseSnapshotId': base_snap if isinstance(base_snap, str) else None,
                        'createdAt': int(intent.get('createdAt') or ended),
                        'ended': int(ended),
                    })

        confirmed = sorted(
            (r for r in records if r['good'] and not r['retired']),
            key=lambda r: (int(r.get('createdAt', 0)), r['id']),
            reverse=True,
        )
        active_record = next((r for r in confirmed if r['snapshotId'] == active_id), None)
        active_fallback_record = (
            active_record
            if active_record is not None
            else next(
                (
                    r for r in sorted(
                        records,
                        key=lambda r: (int(r.get('createdAt', 0)), r['id']),
                        reverse=True,
                    )
                    if r['snapshotId'] == active_id
                ),
                None,
            )
        )
        keep_ids = {r['id'] for r in confirmed[:chosen['keepConfirmed']]} | pin_set
        if active_record is not None:
            keep_ids.add(active_record['id'])

        live_tx = (read(self.status_path, {}) or {}).get('transaction')
        protected_snapshots: set[str] = {active_id} | self._live_boot_protected_ids()
        if active_fallback_record is not None:
            protected_snapshots.add(active_fallback_record['snapshotId'])
            base_snap = active_fallback_record.get('baseSnapshotId')
            if isinstance(base_snap, str) and base_snap:
                protected_snapshots.add(base_snap)
            prev_snap = active_fallback_record.get('previousSnapshotId')
            if isinstance(prev_snap, str) and prev_snap:
                protected_snapshots.add(prev_snap)

        # Pass 1 (fixed-point): evaluate policy retention independent of UUID sort order and
        # populate protected_snapshots before marking any record eligible.
        record_flags: list[tuple[dict[str, Any], bool, bool, bool]] = []
        for record in records:
            in_keep = record['id'] in keep_ids
            unresolved = not record['good'] or record['failed']
            abandoned = (
                unresolved and record['id'] != live_tx
                and record['ended'] is not None
                and record['ended'] <= now_ts - shared_maintenance.ABANDONED
            )
            releasable = abandoned and not record['good']
            within_days = int(record.get('createdAt', 0)) >= cutoff and not releasable
            unresolved_kept = unresolved and not abandoned
            record_flags.append((record, in_keep, within_days, unresolved_kept))
            if not record['retired'] and (in_keep or within_days or unresolved_kept):
                protected_snapshots.add(record['snapshotId'])
                base_snap = record.get('baseSnapshotId')
                if isinstance(base_snap, str) and base_snap:
                    protected_snapshots.add(base_snap)
                if record['good']:
                    prev_snap = record.get('previousSnapshotId')
                    if isinstance(prev_snap, str) and prev_snap:
                        protected_snapshots.add(prev_snap)

        for item in aborted_intents:
            abandoned = (
                item['id'] != live_tx
                and item['ended'] <= now_ts - shared_maintenance.ABANDONED
            )
            if not abandoned:
                protected_snapshots.add(item['snapshotId'])
                if item.get('baseSnapshotId'):
                    protected_snapshots.add(item['baseSnapshotId'])

        # Fixed-point closure: any non-retired record whose snapshot is protected also protects
        # its own baseSnapshotId (without transitively retaining expired rollback chains).
        changed = True
        while changed:
            changed = False
            for record, _, _, _ in record_flags:
                if record['retired']:
                    continue
                if record['snapshotId'] in protected_snapshots:
                    base_snap = record.get('baseSnapshotId')
                    if (isinstance(base_snap, str) and base_snap
                            and base_snap not in protected_snapshots):
                        protected_snapshots.add(base_snap)
                        changed = True

        return {
            'chosen': chosen,
            'pin_set': pin_set,
            'cutoff': cutoff,
            'records': records,
            'aborted_intents': aborted_intents,
            'all_tx_snapshots': all_tx_snapshots,
            'all_tx_base_snapshots': all_tx_base_snapshots,
            'retired_tx_snapshots': retired_tx_snapshots,
            'confirmed': confirmed,
            'live_tx': live_tx,
            'record_flags': record_flags,
            'protected_snapshots': protected_snapshots,
        }

    def _plan_snapshot(self) -> dict[str, Any]:
        self._guard()
        active_id = self._active_root_id()
        now_ts = int(self.now())
        state = self._collect_protection_state(active_id=active_id, now_ts=now_ts)
        chosen = state['chosen']
        pin_set = state['pin_set']
        cutoff = state['cutoff']
        records = state['records']
        aborted_intents = state['aborted_intents']
        all_tx_snapshots = state['all_tx_snapshots']
        all_tx_base_snapshots = state['all_tx_base_snapshots']
        retired_tx_snapshots = state['retired_tx_snapshots']
        confirmed = state['confirmed']
        live_tx = state['live_tx']
        record_flags = state['record_flags']
        protected_snapshots = state['protected_snapshots']

        # Pass 2: mark records eligible ONLY when snap_id is not protected (never exempting
        # releasable records from active/boot/grubenv/retained protection).
        deployments: list[dict[str, Any]] = []
        eligible_tx_ids: list[str] = []
        aborted_tx_ids: list[str] = []
        eligible_snapshots: set[str] = set()

        for record, in_keep, within_days, unresolved_kept in record_flags:
            snap_id = record['snapshotId']
            reasons: list[str] = []
            if in_keep:
                reasons.append('Confirmed, pinned or retained by count')
            if within_days:
                reasons.append('Within retention period')
            if unresolved_kept:
                reasons.append('Unresolved or recently ended deployment')
            if snap_id in protected_snapshots:
                reasons.append('Active, pending or recovery fallback snapshot')

            eligible = not reasons and not record['retired']
            if eligible:
                eligible_tx_ids.append(record['id'])
                eligible_snapshots.add(snap_id)

            deployments.append({
                'id': record['id'],
                'snapshotId': snap_id,
                'createdAt': int(record.get('createdAt', 0)),
                'confirmed': record['good'],
                'pinned': record['id'] in pin_set,
                'retired': record['retired'],
                'eligible': eligible,
                'reasons': reasons,
            })

        # Evaluate aborted staging candidates recorded in intent.json (no deployment.json).
        aborted_by_snap: dict[str, dict[str, Any]] = {}
        for item in aborted_intents:
            snap_id = item['snapshotId']
            aborted_by_snap[snap_id] = item
            abandoned = (
                item['id'] != live_tx
                and item['ended'] <= now_ts - shared_maintenance.ABANDONED
            )
            if abandoned and snap_id not in protected_snapshots:
                aborted_tx_ids.append(item['id'])
                eligible_snapshots.add(snap_id)
            else:
                protected_snapshots.add(snap_id)
                if item.get('baseSnapshotId'):
                    protected_snapshots.add(item['baseSnapshotId'])

        # Enumerate actual @roots/* subvolumes to catch initial root `1` and untracked orphans.
        actual_roots: list[str] = []
        root_mtimes: dict[str, int] = {}
        with self._roots_context() as roots_dir:
            actual_roots = btrfs.list_roots(roots_dir)
            for name in actual_roots:
                try:
                    root_mtimes[name] = int((roots_dir / name).stat().st_mtime)
                except OSError:
                    root_mtimes[name] = now_ts

        all_efi_manifests = arch_boot.load_snapshots(self.efi_dir)
        efi_by_id = {m['id']: m for m in all_efi_manifests}
        # Exclude retired records so any retired-but-unprotected snapshot can be reclaimed as orphan.
        known_tx_snapshots = {
            r['snapshotId'] for r in records if not r['retired']
        } | set(aborted_by_snap)
        orphan_snapshots: list[str] = []
        actual_root_set = set(actual_roots)

        for name in actual_roots:
            if name.endswith('-base'):
                continue
            if name in known_tx_snapshots or name in protected_snapshots:
                continue
            # Only consider @roots/<id> subvolumes demonstrably managed by Cybex OS:
            # present in transactions/*, /efi/cybexos/snapshots/<id>.json, or initial root '1'.
            if name not in all_tx_snapshots and name not in efi_by_id and name != '1':
                protected_snapshots.add(name)
                continue
            if name in retired_tx_snapshots:
                eligible_snapshots.add(name)
                orphan_snapshots.append(name)
            elif name in efi_by_id:
                created_at = int(efi_by_id[name].get('createdAt') or root_mtimes.get(name, now_ts))
                if created_at < cutoff and len(confirmed) >= chosen['keepConfirmed']:
                    eligible_snapshots.add(name)
                    orphan_snapshots.append(name)
                else:
                    protected_snapshots.add(name)
            else:
                mtime = root_mtimes.get(name, now_ts)
                if mtime <= now_ts - shared_maintenance.ABANDONED:
                    eligible_snapshots.add(name)
                    orphan_snapshots.append(name)
                else:
                    protected_snapshots.add(name)

        # Reclaim dangling Cybex-managed `<id>-base` snapshots whose main snapshot is already
        # gone or is being deleted in this same cleanup run.
        for name in actual_roots:
            if not name.endswith('-base'):
                continue
            canonical = name[:-len('-base')]
            if (name in protected_snapshots or canonical in protected_snapshots
                    or name in eligible_snapshots):
                continue
            managed_base = (
                canonical == '1'
                or canonical in all_tx_snapshots
                or canonical in efi_by_id
                or name in all_tx_base_snapshots
            )
            if not managed_base:
                protected_snapshots.add(canonical)
                continue
            if canonical in eligible_snapshots or canonical not in actual_root_set:
                mtime = root_mtimes.get(name, now_ts)
                if (canonical in eligible_snapshots
                        or canonical in retired_tx_snapshots
                        or mtime <= now_ts - shared_maintenance.ABANDONED):
                    eligible_snapshots.add(name)
                    orphan_snapshots.append(name)

        # Never delete any snapshot still referenced as protected!
        snapshots_to_delete = sorted(
            snap for snap in eligible_snapshots
            if not btrfs._is_protected_name(snap, protected_snapshots, active_id)
        )

        # Estimate reclaimable ESP blob bytes from manifests no longer kept.
        kept_manifests = [
            m for m in all_efi_manifests
            if m['id'] not in snapshots_to_delete
        ]
        kept_blobs = {
            blob for m in kept_manifests for blob in (m['kernelBlob'], m['initrdBlob'])
        }
        blobs_dir = self.efi_dir / arch_boot.BLOBS_SUBDIR
        est_blob_bytes = 0
        if blobs_dir.is_dir():
            for path in blobs_dir.iterdir():
                if (path.is_file() and arch_boot.SHA256_RE.fullmatch(path.name)
                        and path.name not in kept_blobs):
                    est_blob_bytes += path.stat().st_size

        material = {
            'policy': chosen,
            'pins': sorted(pin_set),
            'active': active_id,
            'candidates': sorted(eligible_tx_ids),
            'abortedTransactions': sorted(aborted_tx_ids),
            'snapshots': snapshots_to_delete,
        }
        identity = hashlib.sha256(json.dumps(material, sort_keys=True).encode('utf-8')).hexdigest()
        return {
            'identity': identity,
            'policy': chosen,
            'activeSnapshot': active_id,
            'protectedSnapshots': sorted(protected_snapshots),
            'keptManifestIds': sorted({m['id'] for m in kept_manifests} | {active_id}),
            'deployments': deployments,
            'candidates': sorted(eligible_tx_ids),
            'abortedTransactions': sorted(aborted_tx_ids),
            'orphanSnapshots': sorted(orphan_snapshots),
            'snapshots': snapshots_to_delete,
            'estimatedBytes': est_blob_bytes,
        }

    def preview(self) -> dict[str, Any]:
        with locked(self.state / 'operation.lock'):
            self._publish(state='checking', error='', reviewToken=None)
            try:
                plan = self._plan_snapshot()
                plan['id'] = uuid.uuid4().hex
                plan['token'] = hashlib.sha256(
                    json.dumps(plan, sort_keys=True).encode('utf-8'),
                ).hexdigest()
                atomic(self.state / PREVIEW_FILE, plan)
                self._publish(
                    state='ready',
                    reviewId=plan['id'],
                    reviewToken=plan['token'],
                    policy=plan['policy'],
                    deployments=plan['deployments'],
                    candidates=plan['candidates'],
                    estimatedBytes=plan['estimatedBytes'],
                )
                return plan
            except BaseException as error:
                self._publish(
                    state='failed',
                    error=(
                        str(error) if isinstance(error, Failure)
                        else 'Storage cleanup preview failed.'
                    ),
                    reviewToken=None,
                )
                raise

    def clean(
        self,
        identifier: str | None = None,
        token: str | None = None,
        *,
        automatic: bool = False,
    ) -> dict[str, Any] | None:
        with locked(self.state / 'operation.lock', skip_busy=automatic) as acquired:
            if not acquired:
                return None
            if automatic and self.pending_path.exists():
                return self._resume_locked()
            if automatic and not load_policy(self.state)['automatic']:
                return {'skipped': 'disabled'}
            try:
                current = self._plan_snapshot()
                if automatic:
                    plan = current | {'id': uuid.uuid4().hex}
                else:
                    plan = read(self.state / PREVIEW_FILE, {}) or {}
                    if (plan.get('id') != identifier or plan.get('token') != token
                            or plan.get('identity') != current['identity']):
                        raise Failure('The cleanup review is stale. Review storage cleanup again.')
                atomic(self.pending_path, plan | {'phase': 'snapshots'})
                return self._resume_locked()
            except BaseException as error:
                self._publish(
                    state='skipped' if automatic and not self.pending_path.exists() else 'failed',
                    error=str(error) if isinstance(error, Failure) else 'Storage cleanup failed.',
                    reviewToken=None,
                )
                if not automatic:
                    raise
                return None

    def resume(self) -> dict[str, Any] | None:
        with locked(self.state / 'operation.lock'):
            return self._resume_locked()

    def _resume_locked(self) -> dict[str, Any] | None:
        job = read(self.pending_path)
        if not isinstance(job, dict):
            return None
        self._publish(state='cleaning', error='', reviewToken=None)
        try:
            active_id = self._active_root_id()
            self._guard_deploy_state()
            live_state = self._collect_protection_state(
                active_id=active_id,
                now_ts=int(self.now()),
            )
            protected = (
                set(job.get('protectedSnapshots') or [])
                | live_state['protected_snapshots']
            )

            if job.get('phase') == 'snapshots':
                skipped_snapshots: list[str] = list(job.get('skippedSnapshots') or [])
                skipped_set: set[str] = set(skipped_snapshots)
                tx_snap_map: dict[str, str] = {}
                for d in job.get('deployments') or []:
                    if (isinstance(d, dict) and isinstance(d.get('id'), str)
                            and isinstance(d.get('snapshotId'), str)):
                        tx_snap_map[d['id']] = d['snapshotId']
                retired_tx_ids: list[str] = []

                with self._roots_context() as roots_dir:
                    for snap_id in job.get('snapshots') or []:
                        self._guard_deploy_state()
                        live_protected = protected | self._live_boot_protected_ids()
                        if btrfs._is_protected_name(snap_id, live_protected, active_id):
                            if snap_id not in skipped_set:
                                skipped_snapshots.append(snap_id)
                                skipped_set.add(snap_id)
                            continue
                        if snap_id.endswith('-base'):
                            target = roots_dir / snap_id
                            if target.exists():
                                btrfs.delete_snapshot(
                                    target, protected_ids=live_protected, active_id=active_id,
                                    run=self.run,
                                )
                            continue
                        for target_name in (snap_id, f'{snap_id}-base'):
                            target = roots_dir / target_name
                            if target.exists():
                                if btrfs._is_protected_name(target_name, live_protected, active_id):
                                    if target_name not in skipped_set:
                                        skipped_snapshots.append(target_name)
                                        skipped_set.add(target_name)
                                    continue
                                btrfs.delete_snapshot(
                                    target, protected_ids=live_protected, active_id=active_id,
                                    run=self.run,
                                )
                        arch_boot.remove_snapshot_manifest(self.efi_dir, snap_id)

                    for tx_id in list(job.get('candidates') or []) + list(
                        job.get('abortedTransactions') or []
                    ):
                        tx_dir = self.state / 'transactions' / tx_id
                        if not tx_dir.is_dir():
                            continue
                        snap_id = tx_snap_map.get(tx_id)
                        if not snap_id:
                            rec = (
                                read(tx_dir / 'deployment.json')
                                or read(tx_dir / 'intent.json')
                                or {}
                            )
                            if isinstance(rec, dict) and isinstance(rec.get('snapshotId'), str):
                                snap_id = rec['snapshotId']
                        live_protected = protected | self._live_boot_protected_ids()
                        if snap_id and (
                            snap_id in skipped_set
                            or btrfs._is_protected_name(snap_id, live_protected, active_id)
                            or (roots_dir / snap_id).exists()
                        ):
                            continue
                        atomic(
                            tx_dir / 'retired.json',
                            {'at': int(self.now()), 'cleanup': job['id']},
                        )
                        retired_tx_ids.append(tx_id)

                job = job | {
                    'phase': 'efi',
                    'skippedSnapshots': skipped_snapshots,
                    'retiredTransactions': retired_tx_ids,
                }
                atomic(self.pending_path, job)

            reclaimed = 0
            if job.get('phase') == 'efi':
                remaining_manifests = arch_boot.load_snapshots(self.efi_dir)
                if remaining_manifests:
                    grub_runner = (
                        self.run
                        if (self.check_grub_script and self.grub_script_check is None
                            and shutil.which('grub-script-check') is None)
                        else None
                    )
                    # Regenerate and validate grub.cfg BEFORE gc_blobs; surface any GRUB error!
                    arch_boot.generate_grub_cfg(
                        self.efi_dir,
                        remaining_manifests,
                        default_id=active_id,
                        check_script=self.check_grub_script,
                        grub_script_check=self.grub_script_check,
                        run=grub_runner,
                    )
                    kept_ids = {m['id'] for m in remaining_manifests}
                    gc_result = arch_boot.gc_blobs(self.efi_dir, kept_ids)
                    reclaimed += gc_result['reclaimedBytes']

                retired_set = (
                    set(job['retiredTransactions'])
                    if isinstance(job.get('retiredTransactions'), list)
                    else set(job.get('candidates') or [])
                )
                result = self._publish(
                    state='done',
                    error='',
                    reclaimedBytes=reclaimed,
                    lastCleanup=int(self.now()),
                    candidates=[],
                    skippedSnapshots=list(job.get('skippedSnapshots') or []),
                    recoveryPending=False,
                    deployments=[
                        d | {'retired': True, 'eligible': False}
                        if d['id'] in retired_set else d
                        for d in job.get('deployments') or []
                    ],
                )
                self.pending_path.unlink(missing_ok=True)
                syncdir(self.state)
                return result
        except BaseException as error:
            self._publish(
                state='failed',
                error=str(error) if isinstance(error, Failure) else 'Storage cleanup failed.',
                recoveryPending=True,
            )
            raise
        return None

    def pin(self, identifier: str, enabled: bool) -> dict[str, Any]:
        if not isinstance(identifier, str) or not shared_maintenance.ID.fullmatch(identifier):
            raise Failure('Invalid deployment identifier.')
        with locked(self.state / 'operation.lock'):
            self._guard()
            tx_dir = self.state / 'transactions' / identifier
            if not (tx_dir / 'good.json').exists() or (tx_dir / 'retired.json').exists():
                raise Failure('Only retained confirmed recovery points can be pinned.')
            pins = set(read(self.state / PINS_FILE, []) or [])
            pins.add(identifier) if enabled else pins.discard(identifier)
            atomic(self.state / PINS_FILE, sorted(pins))
            plan = self._plan_snapshot()
            return self._publish(
                state='idle',
                reviewToken=None,
                deployments=plan['deployments'],
                candidates=[],
            )
