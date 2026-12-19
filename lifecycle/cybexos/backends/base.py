"""Abstract OS lifecycle backend contract shared by NixOS and Arch Linux."""
from __future__ import annotations

from abc import ABC, abstractmethod
from pathlib import Path
from typing import Any


class OSBackend(ABC):
    """OS-specific lifecycle operations behind the shared Cybex OS CLI and UI."""

    @property
    @abstractmethod
    def name(self) -> str:
        """Identifier of this OS base: `'nixos'` or `'arch'`."""

    @abstractmethod
    def capabilities(self) -> dict[str, Any]:
        """Capability flags describing how updates, region and cleanup behave."""

    # ---- System updates -----------------------------------------------------

    @abstractmethod
    def check_updates(self, *, cached: bool = False) -> dict[str, Any]:
        """Read-only update discovery."""

    @abstractmethod
    def stage_update(
        self,
        scope: str = 'both',
        *,
        request_id: str | None = None,
        **kwargs: Any,
    ) -> Any:
        """Prepare a candidate update without switching the running system."""

    @abstractmethod
    def apply_update(self, transaction: str, review_token: str) -> Any:
        """Apply a previously staged and reviewed update."""

    @abstractmethod
    def confirm_update(self) -> Any:
        """Confirm a trial boot and commit the active deployment."""

    @abstractmethod
    def rollback_update(self, transaction: str | None = None) -> Any:
        """Restore a previous confirmed deployment."""

    @abstractmethod
    def discard_update(self, transaction: str) -> Any:
        """Discard an unapplied staged update or dismiss a finished failure."""

    @abstractmethod
    def update_status(self) -> dict[str, Any]:
        """Return the current reconciled update status."""

    @abstractmethod
    def update_history(self) -> list[dict[str, Any]]:
        """List retained deployment records."""

    @abstractmethod
    def update_log(self, transaction: str) -> str:
        """Return the sanitized build/update log for a deployment."""

    @abstractmethod
    def retry_failed(self, transaction: str) -> dict[str, Any]:
        """Authorize retrying a previously failed deployment."""

    @abstractmethod
    def recover(self) -> Any:
        """Reconcile boot-time trial or interrupted activation state."""

    # ---- Native software ----------------------------------------------------

    @abstractmethod
    def software_catalogue(self) -> dict[str, Any]:
        """Return the curated software catalogue merged with installed state."""

    @abstractmethod
    def software_search(self, query: str = '') -> dict[str, Any]:
        """Search available native packages."""

    @abstractmethod
    def software_check(self, attributes: list[str]) -> dict[str, Any]:
        """Check availability and download metadata for native packages."""

    @abstractmethod
    def software_installed(self) -> dict[str, Any]:
        """List installed and declared native packages."""

    @abstractmethod
    def software_stage(self, payload: dict[str, Any], *, request_id: str | None = None) -> Any:
        """Stage a native software add/remove request."""

    # ---- Storage maintenance ------------------------------------------------

    @abstractmethod
    def maintenance_status(self) -> dict[str, Any]:
        """Return disk space, retention policy and cleanup state."""

    @abstractmethod
    def maintenance_cleanup(
        self,
        action: str = 'preview',
        *arguments: Any,
        automatic: bool = False,
        request_id: str | None = None,
    ) -> Any:
        """Run a storage cleanup action (`preview`, `clean`, `pin`, `resume`, `auto`)."""

    @abstractmethod
    def maintenance_policy(self, payload: dict[str, Any], *, request_id: str | None = None) -> Any:
        """Update the storage retention policy."""

    # ---- Regional configuration ---------------------------------------------

    @abstractmethod
    def region_apply(self, payload: dict[str, Any], *, request_id: str | None = None) -> Any:
        """Stage or apply timezone and locale changes."""

    # ---- Health & candidate validation --------------------------------------

    @abstractmethod
    def health_check(
        self,
        mode: str = 'system',
        *,
        preexisting: tuple[str, ...] = (),
        **kwargs: Any,
    ) -> Any:
        """Run read-only system or desktop health checks."""

    @abstractmethod
    def desktop_check(self, system: str | Path, directory: str | Path, *, run: Any = None) -> None:
        """Validate the candidate compositor configuration in an isolated namespace."""

    # ---- Boot selection -----------------------------------------------------

    @abstractmethod
    def boot_entries(
        self,
        menu_text: str | None = None,
        *,
        settings: dict[str, Any] | None = None,
    ) -> Any:
        """Read the current boot menu entries."""

    @abstractmethod
    def boot_arm_trial(
        self,
        candidate: str,
        previous: str,
        *,
        settings: dict[str, Any] | None = None,
    ) -> None:
        """Arm a one-shot trial boot for `candidate` with `previous` as fallback."""

    @abstractmethod
    def boot_confirm(
        self,
        system: str | None = None,
        *,
        settings: dict[str, Any] | None = None,
    ) -> Any:
        """Commit `system` as default boot or clear the pending boot mark."""

    @abstractmethod
    def boot_restore(
        self,
        system: str | None = None,
        *,
        settings: dict[str, Any] | None = None,
    ) -> None:
        """Restore `system` as persistent default or disarm a pending trial boot."""

    # ---- Automatic background ticks -----------------------------------------

    @abstractmethod
    def automatic_tick(
        self,
        action: str = 'prepare',
        *,
        enqueue: Any = None,
        status: Any = None,
        **kwargs: Any,
    ) -> dict[str, Any]:
        """Run a background update preparation or trial-boot confirmation tick."""
