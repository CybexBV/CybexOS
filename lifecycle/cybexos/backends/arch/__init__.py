"""Arch Linux OS lifecycle backend implementing `OSBackend`."""
from __future__ import annotations

import importlib
from pathlib import Path
import subprocess
import time
from typing import Any

from ... import paths
from ...common import Failure, Runner
from ..base import OSBackend

__all__ = ['ArchBackend']

_SUBMODULES = frozenset({
    'automatic',
    'boot',
    'btrfs',
    'etc_merge',
    'health',
    'machine',
    'maintenance',
    'pointers',
    'region',
    'software',
    'staging',
})

_LAZY_ALIASES = {
    'arch_automatic': 'automatic',
    'arch_boot': 'boot',
    'arch_btrfs': 'btrfs',
    'arch_health': 'health',
    'arch_maintenance': 'maintenance',
    'arch_pointers': 'pointers',
    'arch_region': 'region',
    'arch_software': 'software',
}


def __getattr__(name: str) -> Any:
    if name in _SUBMODULES:
        mod = importlib.import_module(f'.{name}', __name__)
        globals()[name] = mod
        return mod
    if name in _LAZY_ALIASES:
        mod = importlib.import_module(f'.{_LAZY_ALIASES[name]}', __name__)
        globals()[name] = mod
        return mod
    if name == 'ArchStagingEngine':
        cls = importlib.import_module('.staging', __name__).ArchStagingEngine
        globals()[name] = cls
        return cls
    raise AttributeError(f'module {__name__!r} has no attribute {name!r}')


class ArchBackend(OSBackend):
    """OSBackend for Arch Linux with Btrfs root snapshots, ESP blobs and transactional staging."""

    def __init__(
        self,
        *,
        state: str | Path = Path('/var/lib/cybexos'),
        roots_dir: str | Path | None = None,
        live_root: str | Path = Path('/'),
        efi_dir: str | Path = Path('/efi'),
        release: str | Path | None = None,
        policy: str | Path | None = None,
        machine_path: str | Path | None = None,
        software_source: str | Path | None = None,
        vendor_dirs: tuple[Path, ...] | list[Path] | None = None,
        mirrorlist: str | Path | None = None,
        pacman_cache: str | Path = Path('/var/cache/pacman/pkg'),
        manifest_url: str | None = None,
        manifest_keys: dict[str, str] | None = None,
        hold_url: str | None = None,
        hold_keys: dict[str, str] | None = None,
        run: Any = None,
        fetcher: Any = None,
        active_root_fn: Any = None,
        boot_id_fn: Any = None,
        space_check_fn: Any = None,
        desktop_check_fn: Any = None,
        health_check_fn: Any = None,
        root_uuid: str | None = None,
        luks_uuid: str | None = None,
        check_grub_script: bool = True,
        grub_script_check: str | None = None,
        now: Any = time.time,
    ) -> None:
        self.state = Path(state)
        self._roots_dir_arg = Path(roots_dir) if roots_dir is not None else None
        self._roots_dir: Path | None = self._roots_dir_arg
        self.live_root = Path(live_root)
        self.efi_dir = Path(efi_dir)
        self.release = (
            Path(release) if release is not None else self.live_root / 'etc/cybexos/release.json'
        )
        self.policy = (
            Path(policy) if policy is not None else self.live_root / 'etc/cybexos/update.json'
        )
        self.machine_path = (
            Path(machine_path)
            if machine_path is not None
            else self.live_root / 'etc/cybexos/machine.json'
        )
        self.software_source = Path(software_source) if software_source is not None else None
        self._vendor_dirs: tuple[Path, ...] | None = (
            tuple(Path(p) for p in vendor_dirs) if vendor_dirs is not None else None
        )
        self.run = run or Runner()
        self._active_root_fn = active_root_fn
        self._boot_id_fn = boot_id_fn
        self._now = now
        self._check_grub_script = check_grub_script
        self._grub_script_check = grub_script_check

        effective_health = health_check_fn or (lambda mode: self.health_check(mode))
        staging_kwargs: dict[str, Any] = {
            'state': self.state,
            'roots_dir': self._roots_dir_arg,
            'live_root': self.live_root,
            'efi_dir': self.efi_dir,
            'release': self.release,
            'policy': self.policy,
            'mirrorlist': mirrorlist,
            'pacman_cache': pacman_cache,
            'manifest_keys': manifest_keys,
            'hold_keys': hold_keys,
            'run': self.run,
            'fetcher': fetcher,
            'active_root_fn': active_root_fn,
            'boot_id_fn': boot_id_fn,
            'space_check_fn': space_check_fn,
            'desktop_check_fn': desktop_check_fn,
            'health_check_fn': effective_health,
            'root_uuid': root_uuid,
            'luks_uuid': luks_uuid,
            'check_grub_script': check_grub_script,
            'grub_script_check': grub_script_check,
            'now': now,
        }
        if manifest_url is not None:
            staging_kwargs['manifest_url'] = manifest_url
        if hold_url is not None:
            staging_kwargs['hold_url'] = hold_url
        self._staging_kwargs = staging_kwargs
        self._staging_instance: Any = None

    @property
    def roots_dir(self) -> Path:
        if self._roots_dir is None:
            from . import btrfs as arch_btrfs
            self._roots_dir = arch_btrfs.DEFAULT_ROOTS_DIR
        return self._roots_dir

    @roots_dir.setter
    def roots_dir(self, value: str | Path) -> None:
        self._roots_dir = Path(value)

    @property
    def vendor_dirs(self) -> tuple[Path, ...]:
        if self._vendor_dirs is None:
            from . import software as arch_software
            self._vendor_dirs = arch_software.DEFAULT_VENDOR_DIRS
        return self._vendor_dirs

    @vendor_dirs.setter
    def vendor_dirs(self, value: tuple[Path, ...] | list[Path]) -> None:
        self._vendor_dirs = tuple(Path(p) for p in value)

    @property
    def _staging(self) -> Any:
        if self._staging_instance is None:
            from .staging import ArchStagingEngine
            self._staging_instance = ArchStagingEngine(**self._staging_kwargs)
        return self._staging_instance

    @_staging.setter
    def _staging(self, value: Any) -> None:
        self._staging_instance = value

    @property
    def name(self) -> str:
        return 'arch'

    def capabilities(self) -> dict[str, Any]:
        if self.release.is_file() and paths.os_base(self.release) == 'arch':
            return paths.capabilities(self.release)
        return paths.default_capabilities('arch')

    # ---- System updates -----------------------------------------------------

    def check_updates(self, *, cached: bool = False) -> dict[str, Any]:
        return self._staging.check_updates(cached=cached)

    def stage_update(
        self,
        scope: str = 'both',
        *,
        request_id: str | None = None,
        **kwargs: Any,
    ) -> Any:
        return self._staging.stage_update(scope, request_id=request_id, **kwargs)

    def apply_update(
        self,
        transaction: str,
        review_token: str,
        *,
        request_id: str | None = None,
        conflict_resolution: str | None = None,
    ) -> Any:
        return self._staging.apply_update(
            transaction,
            review_token,
            request_id=request_id,
            conflict_resolution=conflict_resolution,
        )

    def confirm_update(self, *, request_id: str | None = None) -> Any:
        return self._staging.confirm_update(request_id=request_id)

    def rollback_update(
        self,
        transaction: str | None = None,
        *,
        request_id: str | None = None,
    ) -> Any:
        return self._staging.rollback_update(transaction, request_id=request_id)

    def discard_update(self, transaction: str, *, request_id: str | None = None) -> Any:
        return self._staging.discard_update(transaction, request_id=request_id)

    def channel_changed(self) -> bool:
        return self._staging.channel_changed()

    def update_status(self) -> dict[str, Any]:
        return self._staging.update_status()

    def update_history(self) -> list[dict[str, Any]]:
        return self._staging.update_history()

    def update_log(self, transaction: str) -> str:
        return self._staging.update_log(transaction)

    def retry_failed(self, transaction: str) -> dict[str, Any]:
        return self._staging.retry_failed(transaction)

    def recover(self) -> Any:
        return self._staging.recover()

    # ---- Native software ----------------------------------------------------

    def software_catalogue(self) -> dict[str, Any]:
        from . import software as arch_software
        return arch_software.catalogue(
            root=self.live_root,
            selected_path=self.state / 'software-selected.json',
            source=self.software_source,
            vendor_dirs=self.vendor_dirs,
            run=self.run,
        )

    def software_search(self, query: str = '') -> dict[str, Any]:
        from . import software as arch_software
        return arch_software.search(
            query,
            root=self.live_root,
            selected_path=self.state / 'software-selected.json',
            vendor_dirs=self.vendor_dirs,
            run=self.run,
        )

    def software_check(self, attributes: list[str]) -> dict[str, Any]:
        from . import software as arch_software
        return arch_software.check(
            attributes,
            source=self.software_source,
            vendor_dirs=self.vendor_dirs,
            run=self.run,
        )

    def software_installed(self) -> dict[str, Any]:
        from . import software as arch_software
        return arch_software.build_software_inventory(
            root=self.live_root,
            selected_path=self.state / 'software-selected.json',
        )

    def software_stage(self, payload: dict[str, Any], *, request_id: str | None = None) -> Any:
        from . import software as arch_software
        plan = arch_software.plan_software_change(
            payload,
            root=self.live_root,
            selected_path=self.state / 'software-selected.json',
            source=self.software_source,
            vendor_dirs=self.vendor_dirs,
        )
        return self._staging.stage_update(
            'local',
            request_id=request_id,
            worker_unit=f'cybexos-software@{request_id}.service' if request_id else None,
            software={'packages': plan['packages'], 'previous': plan['previous']},
            add_packages=plan['add'],
            add_vendor=plan['addVendor'],
            remove_packages=plan['remove'],
        )

    # ---- Storage maintenance ------------------------------------------------

    def _maintenance(self, request_id: str | None = None) -> Any:
        from . import maintenance as arch_maintenance
        return arch_maintenance.ArchMaintenance(
            state=self.state,
            roots_dir=self._roots_dir_arg,
            live_root=self.live_root,
            efi_dir=self.efi_dir,
            run=self.run,
            active_root_fn=self._active_root_fn,
            now=self._now,
            request_id=request_id,
            check_grub_script=self._check_grub_script,
            grub_script_check=self._grub_script_check,
        )

    def maintenance_status(self) -> dict[str, Any]:
        return self._maintenance().status()

    def maintenance_cleanup(
        self,
        action: str = 'preview',
        *arguments: Any,
        automatic: bool = False,
        request_id: str | None = None,
    ) -> Any:
        service = self._maintenance(request_id=request_id)
        if automatic or action == 'auto':
            return service.clean(automatic=True)
        if action in ('preview', 'maintenance-preview'):
            return service.preview()
        if action in ('clean', 'maintenance-clean'):
            return service.clean(*arguments)
        if action in ('pin', 'maintenance-pin'):
            if len(arguments) != 2:
                raise Failure('Invalid storage pin request.')
            enabled = arguments[1] if isinstance(arguments[1], bool) else arguments[1] == 'true'
            return service.pin(arguments[0], enabled)
        if action in ('resume', 'maintenance-resume'):
            return service.resume()
        raise Failure('Invalid storage worker request.')

    def maintenance_policy(self, payload: dict[str, Any], *, request_id: str | None = None) -> Any:
        return self._maintenance(request_id=request_id).update_policy(payload)

    # ---- Regional configuration ---------------------------------------------

    def region_apply(self, payload: dict[str, Any], *, request_id: str | None = None) -> Any:
        from . import region as arch_region
        return arch_region.apply_region(
            payload,
            run=self.run,
            machine_path=self.machine_path,
        )

    # ---- Pointer themes (Arch helper) ---------------------------------------

    def pointer_install(self, theme_id: str, **kwargs: Any) -> dict[str, Any]:
        from . import pointers as arch_pointers
        return arch_pointers.install_theme(theme_id, **kwargs)

    def pointer_remove(self, theme_id: str, **kwargs: Any) -> dict[str, Any]:
        from . import pointers as arch_pointers
        return arch_pointers.remove_theme(theme_id, **kwargs)

    # ---- Health & candidate validation --------------------------------------

    def health_check(
        self,
        mode: str = 'system',
        *,
        preexisting: tuple[str, ...] = (),
        **kwargs: Any,
    ) -> Any:
        from . import health as arch_health
        return arch_health.check(
            mode,
            preexisting=preexisting,
            run=kwargs.pop('run', self.run),
            etc_dir=kwargs.pop('etc_dir', self.live_root / 'etc/cybexos'),
            **kwargs,
        )

    def desktop_check(self, system: str | Path, directory: str | Path, *, run: Any = None) -> None:
        from ... import desktop_check as shared_desktop_check
        shared_desktop_check.verify_compositor(
            system, directory, run=run or subprocess.run, base='arch',
        )

    # ---- Boot selection -----------------------------------------------------

    def _efi_from_settings(self, settings: dict[str, Any] | None) -> Path:
        if isinstance(settings, dict) and isinstance(settings.get('efiDir'), str):
            return Path(settings['efiDir'])
        return self.efi_dir

    def boot_entries(
        self,
        menu_text: str | None = None,
        *,
        settings: dict[str, Any] | None = None,
    ) -> Any:
        from . import boot as arch_boot
        return arch_boot.boot_entries(menu_text, efi_dir=self._efi_from_settings(settings))

    def boot_arm_trial(
        self,
        candidate: str,
        previous: str,
        *,
        settings: dict[str, Any] | None = None,
    ) -> None:
        from . import boot as arch_boot
        arch_boot.arm_trial(
            self._efi_from_settings(settings),
            candidate,
            previous,
            journal_path=self.state / 'arch-boot-journal.json',
            lock_path=self.state / 'boot.lock',
            boot_id=self._boot_id_fn() if self._boot_id_fn is not None else None,
        )

    def boot_confirm(
        self,
        system: str | None = None,
        *,
        settings: dict[str, Any] | None = None,
    ) -> Any:
        from . import boot as arch_boot
        return arch_boot.confirm_entry(
            self._efi_from_settings(settings),
            system,
            journal_path=self.state / 'arch-boot-journal.json',
            lock_path=self.state / 'boot.lock',
        )

    def boot_restore(
        self,
        system: str | None = None,
        *,
        settings: dict[str, Any] | None = None,
    ) -> None:
        from . import boot as arch_boot
        arch_boot.restore_default(
            self._efi_from_settings(settings),
            system,
            journal_path=self.state / 'arch-boot-journal.json',
            lock_path=self.state / 'boot.lock',
        )

    # ---- Automatic background ticks -----------------------------------------

    def automatic_tick(
        self,
        action: str = 'prepare',
        *,
        enqueue: Any = None,
        status: Any = None,
        **kwargs: Any,
    ) -> dict[str, Any]:
        from ... import cli
        from . import automatic as arch_automatic
        return arch_automatic.tick(
            self,
            action,
            enqueue=enqueue or cli.enqueue_update,
            status=status or self.update_status,
            **kwargs,
        )
