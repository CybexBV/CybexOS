"""NixOS lifecycle backend delegating to the existing NixOS implementation."""
from __future__ import annotations

import os
from pathlib import Path
import re
import subprocess
import time
from typing import Any

from .. import paths
from ..common import Failure, Runner, atomic, locked, read
from .base import OSBackend

DEFAULT_STATE = Path('/var/lib/cybexos')
DEFAULT_WORKING = Path('/etc/nixos')
DEFAULT_RELEASE = Path('/etc/cybexos/release.json')
DEFAULT_POLICY = Path('/etc/cybexos/update.json')
DEFAULT_SOFTWARE = Path('/etc/cybexos/software.json')


class NixosBackend(OSBackend):
    """OSBackend for NixOS; delegates directly to the existing NixOS lifecycle modules."""

    def __init__(
        self,
        *,
        engine: Any = None,
        state: str | Path = DEFAULT_STATE,
        working: str | Path = DEFAULT_WORKING,
        release: str | Path = DEFAULT_RELEASE,
        policy: str | Path = DEFAULT_POLICY,
        software: str | Path | None = None,
    ) -> None:
        self._engine_instance = engine
        self.state = Path(getattr(engine, 'state', state))
        self.working = Path(getattr(engine, 'working', working))
        self.release = Path(getattr(engine, 'release', release))
        self.policy = Path(getattr(engine, 'policy', policy))
        if software is not None:
            self.software: Path | None = Path(software)
        elif engine is not None and hasattr(engine, 'software'):
            self.software = Path(engine.software)
        else:
            self.software = None

    @property
    def name(self) -> str:
        return 'nixos'

    def capabilities(self) -> dict[str, Any]:
        if self.release.is_file() and paths.os_base(self.release) == 'nixos':
            return paths.capabilities(self.release)
        return paths.default_capabilities('nixos')

    def _engine(self) -> Any:
        if self._engine_instance is not None:
            return self._engine_instance
        from ..engine import Engine
        return Engine(
            state=self.state,
            working=self.working,
            release=self.release,
            policy=self.policy,
            software=self.software,
        )

    # ---- System updates -----------------------------------------------------

    def check_updates(self, *, cached: bool = False) -> dict[str, Any]:
        if self._engine_instance is not None:
            from ..trust import CHECK_MAX_AGE
            return self._engine_instance.check(CHECK_MAX_AGE if cached else 0)
        from .. import cli
        return cli.run_check(cached=cached)

    def stage_update(
        self,
        scope: str = 'both',
        *,
        request_id: str | None = None,
        software: dict[str, Any] | None = None,
        region: dict[str, Any] | None = None,
        maintenance: dict[str, Any] | None = None,
        channel_max_age: int = 0,
        fallback: bool = False,
        **kwargs: Any,
    ) -> Any:
        engine = self._engine()
        if fallback:
            from .. import cli
            return cli.stage_update(engine, scope, request_id)
        return engine.stage(
            scope,
            software=software,
            region=region,
            maintenance=maintenance,
            request_id=request_id,
            channel_max_age=channel_max_age,
            **kwargs,
        )

    def apply_update(self, transaction: str, review_token: str) -> Any:
        return self._engine().apply(transaction, review_token)

    def confirm_update(self) -> Any:
        return self._engine().confirm()

    def rollback_update(self, transaction: str | None = None) -> Any:
        return self._engine().rollback(transaction)

    def discard_update(self, transaction: str) -> Any:
        return self._engine().discard(transaction)

    def update_status(self) -> dict[str, Any]:
        from .. import cli
        return cli.update_status(
            self.state, self.working, policy=self.policy, software=self.software
        )

    def update_history(self) -> list[dict[str, Any]]:
        found = []
        for tx in sorted((self.state / 'transactions').glob('*')):
            if (tx / 'deployment.json').exists():
                found.append(read(tx / 'deployment.json') | {
                    'good': (tx / 'good.json').exists(),
                    'failed': read(tx / 'failed.json'),
                    'retired': (tx / 'retired.json').exists(),
                    'outcome': read(tx / 'outcome.json'),
                })
        return found

    def update_log(self, transaction: str) -> str:
        if not isinstance(transaction, str) or not re.fullmatch('[0-9a-f]{32}', transaction):
            raise Failure('Invalid deployment identifier')
        path = self.state / 'transactions' / transaction / 'build.log'
        if not path.is_file():
            raise Failure('No build log for this deployment')
        from ..progress import log_line
        with path.open('r', errors='replace') as stream:
            return ''.join(log_line(line) for line in stream)

    def retry_failed(self, transaction: str) -> dict[str, Any]:
        if not isinstance(transaction, str) or not re.fullmatch('[0-9a-f]{32}', transaction):
            raise Failure('Invalid deployment identifier')
        tx = self.state / 'transactions' / transaction
        if not (tx / 'failed.json').exists():
            raise Failure('No failed deployment found')
        with locked(self.state / 'operation.lock'):
            system = read(tx / 'deployment.json')['system']
            authorized = []
            for failed in (self.state / 'transactions').glob('*/failed.json'):
                if read(failed.parent / 'deployment.json', {}).get('system') == system:
                    atomic(failed.parent / 'retry-authorized.json', {'authorizedAt': time.time()})
                    authorized.append(failed.parent.name)
            from ..app_pins import ROLLED_BACK
            if read(self.state / ROLLED_BACK, {}).get('id') in authorized:
                (self.state / ROLLED_BACK).unlink()
        return {'retryAuthorized': transaction, 'sameSystemDeployments': authorized}

    def recover(self) -> Any:
        return self._engine().recover()

    # ---- Native software ----------------------------------------------------

    def _software_installed_path(self) -> Path:
        return self.software if self.software is not None else DEFAULT_SOFTWARE

    def software_catalogue(self) -> dict[str, Any]:
        from .. import software as native
        return native.catalogue(installed=self._software_installed_path(), config=self.working)

    def software_search(self, query: str = '') -> dict[str, Any]:
        from .. import software as native
        return native.search(query, config=self.working, installed=self._software_installed_path())

    def software_check(self, attributes: list[str]) -> dict[str, Any]:
        from .. import software as native
        return native.check(attributes, config=self.working)

    def software_installed(self) -> dict[str, Any]:
        from .. import software as native
        return native.inventory(path=self._software_installed_path(), config=self.working)

    def software_stage(self, payload: dict[str, Any], *, request_id: str | None = None) -> Any:
        return self._engine().stage('local', software=payload, request_id=request_id)

    # ---- Storage maintenance ------------------------------------------------

    def maintenance_status(self) -> dict[str, Any]:
        from ..maintenance import public_status
        return public_status(state=self.state, config=self.working)

    def maintenance_cleanup(
        self,
        action: str = 'preview',
        *arguments: Any,
        automatic: bool = False,
        request_id: str | None = None,
    ) -> Any:
        from ..maintenance import Maintenance
        engine = self._engine()
        service = Maintenance(engine, request_id=request_id)
        if automatic or action == 'auto':
            return service.clean(automatic=True)
        if action in ('preview', 'maintenance-preview'):
            return service.preview()
        if action in ('clean', 'maintenance-clean'):
            return service.clean(*arguments)
        if action in ('pin', 'maintenance-pin'):
            if len(arguments) != 2:
                raise Failure('Invalid storage pin request')
            enabled = arguments[1] if isinstance(arguments[1], bool) else arguments[1] == 'true'
            return service.pin(arguments[0], enabled)
        if action in ('resume', 'maintenance-resume'):
            with locked(engine.state / 'operation.lock'):
                return service.resume()
        raise Failure('Invalid storage worker request')

    def maintenance_policy(self, payload: dict[str, Any], *, request_id: str | None = None) -> Any:
        return self._engine().stage('local', maintenance=payload, request_id=request_id)

    # ---- Regional configuration ---------------------------------------------

    def region_apply(self, payload: dict[str, Any], *, request_id: str | None = None) -> Any:
        return self._engine().stage('local', region=payload, request_id=request_id)

    # ---- Health & candidate validation --------------------------------------

    def health_check(
        self,
        mode: str = 'system',
        *,
        preexisting: tuple[str, ...] = (),
        probes: tuple[str, ...] = (),
        run: Any = None,
        declaration: dict[str, Any] | None = None,
        runtime: str | Path = Path('/run/user'),
        **kwargs: Any,
    ) -> Any:
        from .. import health
        runner = run or Runner()
        decl = read('/etc/cybexos/health-services.json') if declaration is None else declaration
        runtime_path = Path(runtime)
        if mode == 'baseline':
            return health.baseline(runner, decl, health.desktop_sessions(runner, runtime_path))
        if mode == 'report':
            return health.reported(runner, decl, health.desktop_sessions(runner, runtime_path))
        if mode == 'system':
            health.system_services(runner, decl, set(preexisting))
            if not paths.booted_system_root('nixos').exists():
                raise Failure('Booted system identity missing')
            return {'ok': True}
        if mode in ('desktop', 'desktop-required'):
            sessions = health.desktop_sessions(runner, runtime_path)
            share = Path(os.environ.get('CYBEXOS_UPDATER_SHARE') or paths.share_dir('nixos'))
            guard = str(share / 'lib/quickshell-live')
            expected = read(share / 'desktop-runtime.json') if mode == 'desktop-required' else None
            for _, prefix in sessions:
                health.user_services(prefix, runner, decl, set(preexisting))
                health.desktop(prefix, runner, guard, expected)
                health.probe_desktop(prefix, runner, probes, login=mode == 'desktop-required')
            if not sessions and mode == 'desktop-required':
                raise Failure(
                    'No authenticated Cybex OS desktop session. Sign in before confirming.'
                )
            return {'ok': True}
        raise Failure('Unknown health mode: ' + mode)

    def desktop_check(self, system: str | Path, directory: str | Path, *, run: Any = None) -> None:
        from ..desktop_check import verify_compositor
        verify_compositor(system, directory, run=run or subprocess.run, base='nixos')

    # ---- Boot selection -----------------------------------------------------

    def boot_entries(
        self,
        menu_text: str | None = None,
        *,
        settings: dict[str, Any] | None = None,
    ) -> Any:
        from .. import boot
        if menu_text is None:
            cfg = read(boot.CONFIG) if settings is None else settings
            if not isinstance(cfg, dict) or not isinstance(cfg.get('menu'), str):
                raise Failure('This system has no supported boot selection configuration')
            menu_text = Path(cfg['menu']).read_text(encoding='utf-8')
        return boot.menu(menu_text)

    def boot_arm_trial(
        self,
        candidate: str,
        previous: str,
        *,
        settings: dict[str, Any] | None = None,
    ) -> None:
        from .. import boot
        boot.trial([candidate, previous], settings=settings)

    def boot_confirm(
        self,
        system: str | None = None,
        *,
        settings: dict[str, Any] | None = None,
    ) -> Any:
        from .. import boot
        if system is not None:
            boot.trial(['--commit', system], settings=settings)
            return True
        return boot.confirm_start(settings=settings)

    def boot_restore(
        self,
        system: str | None = None,
        *,
        settings: dict[str, Any] | None = None,
    ) -> None:
        from .. import boot
        if system is not None:
            boot.trial(['--restore', system], settings=settings)
        else:
            boot.trial(['--disarm'], settings=settings)

    # ---- Automatic background ticks -----------------------------------------

    def automatic_tick(
        self,
        action: str = 'prepare',
        *,
        enqueue: Any = None,
        status: Any = None,
        **kwargs: Any,
    ) -> dict[str, Any]:
        from .. import automatic, cli
        from ..config_tree import config_digest
        engine = self._engine()
        submit = enqueue or cli.enqueue_update
        read_status = status or self.update_status
        if action in ('prepare', 'update-auto'):
            return automatic.prepare(engine, submit, read_status, config_digest, **kwargs)
        if action in ('confirm', 'update-confirm'):
            return automatic.confirm(engine, submit, read_status)
        raise Failure(f'Unknown automatic action: {action}')
