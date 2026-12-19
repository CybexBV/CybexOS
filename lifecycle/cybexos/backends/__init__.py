"""OS backend factory for Cybex OS lifecycle operations."""
from __future__ import annotations

import importlib
from typing import Any

from .. import paths
from ..common import Failure
from .base import OSBackend
from .nixos import NixosBackend

__all__ = ['OSBackend', 'NixosBackend', 'get_backend']


def get_backend(base: str | None = None, **kwargs: Any) -> OSBackend:
    """Return the `OSBackend` for `base` (defaults to active `/etc/cybexos/release.json`)."""
    resolved = paths.os_base() if base is None else base
    if resolved == 'nixos':
        return NixosBackend(**kwargs)
    if resolved == 'arch':
        try:
            module = importlib.import_module('.arch', __package__)
        except ModuleNotFoundError as error:
            if error.name in (f'{__package__}.arch', 'cybexos.backends.arch'):
                raise Failure(
                    'The Arch Linux lifecycle backend is not installed in this build.'
                ) from None
            raise
        backend_cls = getattr(module, 'ArchBackend', None)
        if backend_cls is None:
            raise Failure('The Arch Linux lifecycle backend is incomplete.')
        return backend_cls(**kwargs)
    raise Failure(f'Unsupported Cybex OS base: {resolved}')
