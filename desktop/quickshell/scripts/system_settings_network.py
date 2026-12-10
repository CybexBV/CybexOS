"""Common profile editor using libnm validation and NM-owned rollback.

VPN and hotspot requests are answered by network-tool.py, the nmcli helper
the drawer uses too, so both surfaces share one implementation. The page's
VPN list and hotspot status are read from the libnm client this service
already holds, in the same shape network-tool.py's connection_extras() gives.
"""
import os
import socket
import struct
import sys
import time

BUS = 'org.freedesktop.NetworkManager'
ROOT = '/org/freedesktop/NetworkManager'
CONNECTION = BUS + '.Settings.Connection'
DEVICE_IFACE = BUS + '.Device'
WIFI_IFACE = BUS + '.Device.Wireless'
ACTIVE_IFACE = BUS + '.Connection.Active'
PHYSICAL = ('802-3-ethernet', '802-11-wireless')
NM_DEVICE_ETHERNET = 1
NM_DEVICE_WIFI = 2
NM_WIFI_CAP_AP = 0x40
NM_ACTIVE_FLAG_EXTERNAL = 0x80
NM_DBUS_LIMIT = 4194304
_CHECKPOINT_PREFIX = '/org/freedesktop/NetworkManager/Checkpoint/'
# The same values as network-tool.py's VPN_LABELS, HOTSPOT_*, UUID_RE and
# IFACE_RE: the snapshot must not compile that helper or import `re` just to read them.
VPN_LABELS = {'openvpn': 'OpenVPN', 'openconnect': 'OpenConnect', 'vpnc': 'Cisco IPsec', 'ssh': 'SSH',
              'l2tp': 'L2TP', 'pptp': 'PPTP', 'strongswan': 'IPsec', 'libreswan': 'IPsec',
              'fortisslvpn': 'Fortinet SSL', 'sstp': 'SSTP', 'wireguard': 'WireGuard'}
HOTSPOT_UUID = '6f1c2d9a-3b7e-4c5a-9e21-c7b0f4a8d153'
HOTSPOT_NAME = 'Cybex OS hotspot'
_HEX = frozenset('0123456789abcdefABCDEF')
_IFACE_CHARS = frozenset('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.:@+-')


def _is_uuid(value):
    return (isinstance(value, str) and len(value) == 36
            and value[8] == '-' and value[13] == '-' and value[18] == '-' and value[23] == '-'
            and all(ch in _HEX for idx, ch in enumerate(value) if idx not in (8, 13, 18, 23)))


def _is_iface(value):
    return isinstance(value, str) and 1 <= len(value) <= 64 and all(ch in _IFACE_CHARS for ch in value)


def _is_checkpoint(value):
    return (isinstance(value, str) and value.startswith(_CHECKPOINT_PREFIX)
            and len(value) > len(_CHECKPOINT_PREFIX)
            and value[len(_CHECKPOINT_PREFIX):].isascii()
            and value[len(_CHECKPOINT_PREFIX):].isdigit())
# nmcli's words for active-connection and device states (LC_ALL=C).
ACTIVE_STATES = {1: 'activating', 2: 'activated', 3: 'deactivating', 4: 'deactivated'}
DEVICE_STATES = {10: 'unmanaged', 20: 'unavailable', 30: 'disconnected', 40: 'connecting (prepare)',
                 50: 'connecting (configuring)', 60: 'connecting (need authentication)',
                 70: 'connecting (getting IP configuration)', 80: 'connecting (checking IP connectivity)',
                 90: 'connecting (starting secondary connections)', 100: 'connected', 110: 'deactivating',
                 120: 'connection failed'}
EXTERNAL_DEVICE_STATES = {100: 'connected (externally)', 110: 'deactivating (externally)',
                          120: 'deactivating (externally)', **{state: 'connecting (externally)'
                                                               for state in (40, 50, 60, 70, 80, 90)}}
# nmcli ranks an active connection's states this way when a profile has several.
STATE_RANK = {2: 4, 1: 3, 3: 2, 4: 1}


def ip_values(text, family, addresses=False):
    import ipaddress
    import re
    if not isinstance(text, str) or len(text) > 4096:
        raise ValueError('Invalid IP configuration')
    result = []
    for value in re.split(r'[,\s]+', text.strip()):
        if not value:
            continue
        try:
            ip = ipaddress.ip_interface(value) if addresses else ipaddress.ip_address(value)
        except ValueError as error:
            raise ValueError('Enter valid IP addresses, using address/prefix for manual addresses') from error
        if ip.version != family or '%' in value or (addresses and '/' not in value):
            raise ValueError('Use the correct IP version and include a prefix for manual addresses')
        result.append(ip)
    if len(result) > 16:
        raise ValueError('Enter at most sixteen addresses')
    return result


_network_tool_cache = None


def network_tool():
    global _network_tool_cache
    if _network_tool_cache is None:
        import importlib.util
        from pathlib import Path
        spec = importlib.util.spec_from_file_location('network_tool', Path(__file__).with_name('network-tool.py'))
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        _network_tool_cache = module
    return _network_tool_cache


def connection_extras():
    try:
        return network_tool().connection_extras()
    except Exception:
        # A failing VPN or hotspot read must not hide the profiles this page
        # edits; the VPN group says its list could not be read.
        return dict(vpns=[], hotspot=dict(available=False), extrasError=True)


def default_hotspot_ssid():
    # network-tool.py's default_hotspot_ssid().
    host = socket.gethostname().split('.', 1)[0].strip()
    if not host or host.lower() in ('localhost', 'localhost-live'):
        return 'Cybex OS hotspot'
    name = f'{host} hotspot'
    while len(name.encode('utf-8')) > 32:
        host = host[:-1]
        name = f'{host} hotspot'
    return name


def choose_hotspot_device(devices, active_interface=''):
    # network-tool.py's choose_hotspot_device().
    if active_interface:
        current = next((device for device in devices if device['interface'] == active_interface), None)
        if current:
            return current
    capable = [device for device in devices if device['ap'] is not False]
    if not capable:
        return None
    return sorted(capable, key=lambda device: (device['state'] == 'unavailable', device['connected']))[0]


def connection_action(kind, request):
    tool = network_tool()
    handler = tool.vpn_action if kind == 'vpn' else tool.hotspot_action
    try:
        result = handler(dict(request, action=str(request.get('op', ''))))
    except tool.ToolError as error:
        raise ValueError(error.message) from error
    result.pop('success', None)
    return result


def validate_edit(request):
    if not isinstance(request.get('autoconnect'), bool) or request.get('metered') not in (0, 1, 2):
        raise ValueError('Invalid connection preferences')
    for family in (4, 6):
        data = request.get('ipv' + str(family))
        if not isinstance(data, dict) or data.get('method') not in ('auto', 'manual', 'disabled'):
            raise ValueError('Choose automatic, manual or disabled IP configuration')
        if not isinstance(data.get('autoDns'), bool):
            raise ValueError('Invalid automatic DNS setting')
        addresses = ip_values(data.get('addresses', ''), family, True)
        gateway = ip_values(data.get('gateway', ''), family)
        ip_values(data.get('dns', ''), family)
        if len(gateway) > 1:
            raise ValueError('Enter one gateway per IP version')
        if data['method'] == 'manual' and not addresses:
            raise ValueError('Manual configuration requires at least one address and prefix')
    if all(request['ipv' + str(f)]['method'] == 'disabled' for f in (4, 6)):
        raise ValueError('Enable at least one IP version')


def _ip_snapshot_dbus(cfg, family):
    if not isinstance(cfg, dict):
        return dict(method='auto', addresses='', gateway='', dns='', autoDns=True)
    method = str(cfg.get('method') or 'auto')
    addr_list = []
    legacy_gw = ''
    addr_data = cfg.get('address-data')
    if isinstance(addr_data, list) and addr_data:
        for item in addr_data:
            if isinstance(item, dict) and 'address' in item and 'prefix' in item:
                addr_list.append(f"{item['address']}/{item['prefix']}")
    else:
        legacy = cfg.get('addresses')
        if isinstance(legacy, list):
            for entry in legacy:
                if family == 4 and isinstance(entry, (list, tuple)) and len(entry) >= 2:
                    addr_list.append(f"{socket.inet_ntop(socket.AF_INET, struct.pack('=I', int(entry[0])))}/{int(entry[1])}")
                    if not legacy_gw and len(entry) >= 3 and int(entry[2]):
                        legacy_gw = socket.inet_ntop(socket.AF_INET, struct.pack('=I', int(entry[2])))
                elif family == 6 and isinstance(entry, (list, tuple)) and len(entry) >= 2 and len(entry[0]) == 16:
                    addr_list.append(f"{socket.inet_ntop(socket.AF_INET6, bytes(entry[0]))}/{int(entry[1])}")
                    if not legacy_gw and len(entry) >= 3 and len(entry[2]) == 16 and any(entry[2]):
                        legacy_gw = socket.inet_ntop(socket.AF_INET6, bytes(entry[2]))
    gateway = str(cfg.get('gateway') or legacy_gw or '')
    dns_list = []
    dns_data = cfg.get('dns-data')
    if isinstance(dns_data, list) and dns_data:
        dns_list = [str(item) for item in dns_data]
    else:
        legacy_dns = cfg.get('dns')
        if isinstance(legacy_dns, list):
            for entry in legacy_dns:
                if family == 4:
                    dns_list.append(socket.inet_ntop(socket.AF_INET, struct.pack('=I', int(entry))))
                elif family == 6 and isinstance(entry, (list, tuple, bytes, bytearray)) and len(entry) == 16:
                    dns_list.append(socket.inet_ntop(socket.AF_INET6, bytes(entry)))
    return dict(method=method, addresses=', '.join(addr_list), gateway=gateway,
                dns=', '.join(dns_list), autoDns=not bool(cfg.get('ignore-auto-dns', False)))


def snapshot_dbus():
    """Read-only NetworkManager snapshot over the system D-Bus Unix socket.

    Skips importing PyGObject/libnm on read-only snapshots. Returns None on any
    unexpected bus address or wire error so NetworkSettings falls back to libnm.
    """
    address = os.environ.get('DBUS_SYSTEM_BUS_ADDRESS')
    if address:
        if not address.startswith('unix:path=') or ',' in address or ';' in address:
            return None
        bus_path = address[len('unix:path='):]
    else:
        bus_path = '/run/dbus/system_bus_socket'
    from system_settings_region import DBUS_TIMEOUT, _method_call, _read_message
    deadline = time.monotonic() + DBUS_TIMEOUT
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM | socket.SOCK_CLOEXEC) as conn:
            conn.settimeout(DBUS_TIMEOUT)
            conn.connect(bus_path)
            conn.sendall(b'\0AUTH EXTERNAL ' + str(os.getuid()).encode().hex().encode() + b'\r\n')
            reply = b''
            while not reply.endswith(b'\r\n'):
                chunk = conn.recv(512)
                if not chunk or len(reply) > 512:
                    return None
                reply += chunk
            if not reply.startswith(b'OK '):
                return None
            conn.sendall(b'BEGIN\r\n'
                         + _method_call(1, 'org.freedesktop.DBus', '/org/freedesktop/DBus',
                                        'org.freedesktop.DBus', 'Hello')
                         + _method_call(2, BUS, '/org/freedesktop',
                                        'org.freedesktop.DBus.ObjectManager', 'GetManagedObjects'))
            managed = None
            while managed is None:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return None
                conn.settimeout(remaining)
                kind, fields, body = _read_message(conn, limit=NM_DBUS_LIMIT)
                serial = fields.get(5)
                if kind == 3 and serial in (1, 2):
                    return None
                if kind == 2 and serial == 2:
                    if len(body) != 1 or not isinstance(body[0], dict):
                        return None
                    managed = body[0]
            conn_items = []
            devices_map = {}
            actives_map = {}
            for obj_path, ifaces in managed.items():
                if not isinstance(ifaces, dict):
                    continue
                if CONNECTION in ifaces:
                    props = ifaces[CONNECTION]
                    if not isinstance(props, dict) or 'VersionId' not in props:
                        return None
                    conn_items.append((obj_path, props))
                if DEVICE_IFACE in ifaces and isinstance(ifaces[DEVICE_IFACE], dict):
                    devices_map[obj_path] = (ifaces[DEVICE_IFACE], ifaces.get(WIFI_IFACE) or {})
                if ACTIVE_IFACE in ifaces and isinstance(ifaces[ACTIVE_IFACE], dict):
                    actives_map[obj_path] = ifaces[ACTIVE_IFACE]
            pending = {}
            burst = bytearray()
            next_serial = 3
            for obj_path, _ in conn_items:
                pending[next_serial] = obj_path
                burst += _method_call(next_serial, BUS, obj_path, CONNECTION, 'GetSettings')
                next_serial += 1
            if burst:
                conn.sendall(burst)
            settings_by_path = {}
            while len(settings_by_path) < len(pending):
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return None
                conn.settimeout(remaining)
                kind, fields, body = _read_message(conn, limit=NM_DBUS_LIMIT)
                serial = fields.get(5)
                if serial not in pending:
                    continue
                if kind == 3:
                    return None
                if kind == 2:
                    if len(body) != 1 or not isinstance(body[0], dict):
                        return None
                    settings_by_path[pending[serial]] = body[0]
        return _build_dbus_snapshot(conn_items, devices_map, actives_map, settings_by_path)
    except (OSError, ValueError, UnicodeError, struct.error, IndexError, KeyError, TypeError, RecursionError):
        return None


def _build_dbus_snapshot(conn_items, devices_map, actives_map, settings_by_path):
    actives_by_uuid = {}
    for active in actives_map.values():
        uuid = str(active.get('Uuid') or '')
        if not uuid:
            continue
        rank = STATE_RANK.get(int(active.get('State', 0)), 0)
        prev = actives_by_uuid.get(uuid)
        if prev is None or rank > STATE_RANK.get(int(prev.get('State', 0)), 0):
            actives_by_uuid[uuid] = active

    profiles = []
    records = []
    for obj_path, props in conn_items:
        settings = settings_by_path.get(obj_path) or {}
        c = settings.get('connection')
        if not isinstance(c, dict):
            continue
        kind = str(c.get('type') or '')
        uuid = str(c.get('uuid') or '')
        name = str(c.get('id') or '')
        active = actives_by_uuid.get(uuid)
        active_state = ACTIVE_STATES.get(int(active.get('State', 0)), 'unknown') if active else ''
        dev_names = ','.join(
            str(devices_map[dp][0].get('Interface') or '')
            for dp in (active.get('Devices') or () if active else ())
            if dp in devices_map and devices_map[dp][0].get('Interface')
        )
        records.append(dict(settings=settings, name=name, uuid=uuid, type=kind, active=active,
                            state='' if active_state == 'deactivated' else active_state,
                            device=dev_names, timestamp=int(c.get('timestamp') or 0), path=obj_path))
        if kind not in PHYSICAL:
            continue
        wireless = settings.get('802-11-wireless')
        if isinstance(wireless, dict) and wireless.get('mode') == 'ap':
            continue
        ip4 = _ip_snapshot_dbus(settings.get('ipv4'), 4)
        ip6 = _ip_snapshot_dbus(settings.get('ipv6'), 6)
        supported = all(ip['method'] in ('auto', 'manual', 'disabled') for ip in (ip4, ip6))
        profiles.append(dict(uuid=uuid, name=name, version=str(int(props['VersionId'])),
                             kind=kind, active=active is not None, supported=supported,
                             autoconnect=bool(c.get('autoconnect', True)),
                             metered=int(c.get('metered', 0)), ipv4=ip4, ipv6=ip6))

    devices = [dict(name=str(d.get('Interface') or ''), state=int(d.get('State', 0)))
               for d, _ in devices_map.values()
               if int(d.get('DeviceType', 0)) in (NM_DEVICE_ETHERNET, NM_DEVICE_WIFI)]

    vpns = []
    for record in records:
        if record['type'] not in ('vpn', 'wireguard') or not _is_uuid(record['uuid']):
            continue
        wireguard = record['type'] == 'wireguard'
        vpn = dict(name=record['name'], uuid=record['uuid'], type=record['type'],
                   kind='wireguard' if wireguard else '', label='WireGuard' if wireguard else 'VPN',
                   state=record['state'], active=record['state'] == 'activated',
                   device=record['device'], timestamp=max(0, record['timestamp']))
        plugin = record['settings'].get('vpn') if not wireguard else None
        service = str(plugin.get('service-type') or '') if isinstance(plugin, dict) else ''
        vkind = service.rsplit('.', 1)[-1].strip().lower() if service else ''
        if vkind:
            vpn['kind'], vpn['label'] = vkind, VPN_LABELS.get(vkind, 'VPN')
        vpns.append(vpn)
    vpns.sort(key=lambda item: (item['name'].casefold(), item['uuid']))

    wifi_devs = []
    for d, wd in devices_map.values():
        iface = str(d.get('Interface') or '')
        if int(d.get('DeviceType', 0)) != NM_DEVICE_WIFI or not _is_iface(iface):
            continue
        state_num = int(d.get('State', 0))
        active = actives_map.get(d.get('ActiveConnection'))
        external = active is not None and bool(int(active.get('StateFlags', 0)) & NM_ACTIVE_FLAG_EXTERNAL)
        words = (EXTERNAL_DEVICE_STATES.get(state_num) if external else None) or DEVICE_STATES.get(state_num, 'unknown')
        wifi_devs.append(dict(interface=iface, state=words, connected=words == 'connected',
                              connection=str(active.get('Id') or '') if active else '',
                              uuid=str(active.get('Uuid') or '') if active else '',
                              ap=bool(int(wd.get('WirelessCapabilities', 0)) & NM_WIFI_CAP_AP)))

    number = lambda p: int(p.rsplit('/', 1)[-1]) if p.rsplit('/', 1)[-1].isdigit() else 0  # noqa: E731
    ordered = sorted(records, key=lambda r: (r['active'] is None, number(r['path'])))
    hs = next((item for item in ordered if item['uuid'] == HOTSPOT_UUID), None) or next(
        (item for item in ordered if item['name'] == HOTSPOT_NAME and item['type'] == '802-11-wireless'
         and _is_uuid(item['uuid'])), None)
    hs_state = hs['state'] if hs else ''
    active_iface = hs['device'] if hs and hs_state else ''
    hs_dev = choose_hotspot_device(wifi_devs, active_iface)
    ssid = default_hotspot_ssid()
    profile_iface = ''
    if hs:
        w = hs['settings'].get('802-11-wireless')
        raw_ssid = w.get('ssid') if isinstance(w, dict) else None
        if isinstance(raw_ssid, (list, tuple, bytes, bytearray)) and raw_ssid:
            decoded = bytes(raw_ssid).decode('utf-8', 'replace')
            if decoded:
                ssid = decoded
        c_dict = hs['settings'].get('connection')
        if isinstance(c_dict, dict):
            profile_iface = str(c_dict.get('interface-name') or '')
    hosting = bool(hs_dev and hs_state in ('activated', 'activating'))
    drops = bool(hs_dev and not hosting and hs_dev['connected']
                 and hs_dev['uuid'] != (hs['uuid'] if hs else ''))
    hotspot = dict(available=bool(wifi_devs), supported=hs_dev is not None,
                   interface=hs_dev['interface'] if hs_dev else '', profileInterface=profile_iface,
                   radioOff=bool(hs_dev and hs_dev['state'] == 'unavailable' and not hosting),
                   configured=hs is not None, uuid=hs['uuid'] if hs else '', ssid=ssid,
                   state=hs_state, active=hs_state == 'activated', dropsWifi=drops,
                   wifiConnection=hs_dev['connection'] if drops and hs_dev else '')
    return dict(profiles=sorted(profiles, key=lambda p: (not p['active'], p['name'])),
                devices=devices, vpns=vpns, hotspot=hotspot)


class NetworkSettings:
    def __init__(self):
        self.client = None
        self.bus = None

    def _ensure_nm(self):
        if getattr(self, 'client', None) is not None or getattr(self, 'NM', None) is not None:
            return
        if 'site' not in sys.modules:
            import site
            site.main()
        import gi
        gi.require_version('NM', '1.0')
        from gi.repository import Gio, GLib, NM
        self.Gio, self.GLib, self.NM = Gio, GLib, NM
        self.client = NM.Client.new(None)
        self.bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)

    def call(self, path, interface, method, signature=None, values=()):
        args = signature if isinstance(signature, self.GLib.Variant) else (
            self.GLib.Variant(signature, values) if signature else None)
        return self.bus.call_sync(BUS, path, interface, method, args, None,
                                  self.Gio.DBusCallFlags.ALLOW_INTERACTIVE_AUTHORIZATION,
                                  20000, None).unpack()

    def ip_snapshot(self, config, family):
        if not config:
            return dict(method='auto', addresses='', gateway='', dns='', autoDns=True)
        return dict(method=config.props.method or 'auto',
                    addresses=', '.join(f'{config.get_address(i).get_address()}/{config.get_address(i).get_prefix()}'
                                        for i in range(config.get_num_addresses())),
                    gateway=config.props.gateway or '',
                    dns=', '.join(config.get_dns(i) for i in range(config.get_num_dns())),
                    autoDns=not config.props.ignore_auto_dns)

    def active_for(self, uuid):
        return next((a for a in self.client.get_active_connections() if a.get_uuid() == uuid), None)

    def snapshot(self):
        profiles = []
        for connection in self.client.get_connections():
            setting = connection.get_setting_connection()
            kind = setting.props.type
            if kind not in PHYSICAL:
                continue
            # An access point (the hotspot) has its own group on the page.
            wireless = connection.get_setting_wireless()
            if wireless is not None and wireless.props.mode == 'ap':
                continue
            ip4 = self.ip_snapshot(connection.get_setting_ip4_config(), 4)
            ip6 = self.ip_snapshot(connection.get_setting_ip6_config(), 6)
            supported = all(ip['method'] in ('auto', 'manual', 'disabled') for ip in (ip4, ip6))
            profiles.append(dict(uuid=connection.get_uuid(), name=connection.get_id(),
                                 version=str(connection.get_version_id()),
                                 kind=kind, active=self.active_for(connection.get_uuid()) is not None,
                                 supported=supported, autoconnect=setting.props.autoconnect,
                                 metered=int(setting.props.metered), ipv4=ip4, ipv6=ip6))
        devices = [dict(name=d.get_iface(), state=int(d.get_state())) for d in self.client.get_devices()
                   if d.get_device_type() in (self.NM.DeviceType.ETHERNET, self.NM.DeviceType.WIFI)]
        return dict(profiles=sorted(profiles, key=lambda p: (not p['active'], p['name'])), devices=devices,
                    **self.extras())

    def extras(self):
        try:
            return self.client_extras()
        except Exception:
            # As connection_extras(): a failing VPN or hotspot read must not
            # hide the profiles this page edits.
            return dict(vpns=[], hotspot=dict(available=False), extrasError=True)

    def client_extras(self):
        """network-tool.py's connection_extras() without running nmcli.

        One record per profile, as `nmcli connection show` prints it: the
        profile's own values, and its most advanced active connection's
        state and devices.
        """
        rank = lambda active: STATE_RANK.get(int(active.get_state()), 0)
        actives = {}
        for active in self.client.get_active_connections():
            uuid = active.get_uuid()
            if uuid not in actives or rank(active) > rank(actives[uuid]):
                actives[uuid] = active
        records = []
        for connection in self.client.get_connections():
            setting = connection.get_setting_connection()
            if setting is None:
                continue
            active = actives.get(connection.get_uuid())
            state = ACTIVE_STATES.get(int(active.get_state()), 'unknown') if active else ''
            records.append(dict(connection=connection, name=connection.get_id() or '',
                                uuid=connection.get_uuid() or '', type=setting.props.type or '',
                                active=active, state='' if state == 'deactivated' else state,
                                device=','.join(d.get_iface() for d in active.get_devices() if d.get_iface())
                                if active else '',
                                timestamp=int(setting.props.timestamp or 0),
                                path=connection.get_path() or ''))
        vpns = []
        for record in records:
            if record['type'] not in ('vpn', 'wireguard') or not _is_uuid(record['uuid']):
                continue
            wireguard = record['type'] == 'wireguard'
            vpn = dict(name=record['name'], uuid=record['uuid'], type=record['type'],
                       kind='wireguard' if wireguard else '', label='WireGuard' if wireguard else 'VPN',
                       state=record['state'], active=record['state'] == 'activated',
                       device=record['device'], timestamp=max(0, record['timestamp']))
            plugin = record['connection'].get_setting_vpn() if not wireguard else None
            service = (plugin.props.service_type or '') if plugin is not None else ''
            kind = service.rsplit('.', 1)[-1].strip().lower() if service else ''
            if kind:
                vpn['kind'], vpn['label'] = kind, VPN_LABELS.get(kind, 'VPN')
            vpns.append(vpn)
        vpns.sort(key=lambda vpn: (vpn['name'].casefold(), vpn['uuid']))
        return dict(vpns=vpns, hotspot=self.hotspot_status(records))

    def wifi_devices(self):
        devices = []
        for device in self.client.get_devices():
            interface = device.get_iface() or ''
            if device.get_device_type() != self.NM.DeviceType.WIFI or not _is_iface(interface):
                continue
            state = int(device.get_state())
            active = device.get_active_connection()
            external = active is not None and bool(
                int(active.get_state_flags()) & int(self.NM.ActivationStateFlags.EXTERNAL))
            words = (EXTERNAL_DEVICE_STATES.get(state) if external else None) or DEVICE_STATES.get(state, 'unknown')
            devices.append(dict(interface=interface, state=words, connected=words == 'connected',
                                connection=(active.get_id() or '') if active else '',
                                uuid=(active.get_uuid() or '') if active else '',
                                ap=bool(int(device.get_capabilities()) & int(self.NM.DeviceWifiCapabilities.AP))))
        return devices

    def hotspot_status(self, records):
        """network-tool.py's hotspot_status() over the client's records."""
        devices = self.wifi_devices()
        # nmcli lists active profiles first, then by name and D-Bus path.
        number = lambda path: int(path.rsplit('/', 1)[-1]) if path.rsplit('/', 1)[-1].isdigit() else 0
        ordered = sorted(records, key=lambda record: (record['active'] is None, number(record['path'])))
        record = next((item for item in ordered if item['uuid'] == HOTSPOT_UUID), None) or next(
            (item for item in ordered if item['name'] == HOTSPOT_NAME and item['type'] == '802-11-wireless'
             and _is_uuid(item['uuid'])), None)
        state = record['state'] if record else ''
        active_interface = record['device'] if record and state else ''
        device = choose_hotspot_device(devices, active_interface)
        ssid = default_hotspot_ssid()
        profile_interface = ''
        if record:
            connection = record['connection']
            wireless = connection.get_setting_wireless()
            raw = wireless.get_ssid() if wireless is not None else None
            data = raw.get_data() if raw is not None else b''
            if data:
                ssid = self.NM.utils_ssid_to_utf8(data) or ssid
            profile_interface = connection.get_interface_name() or ''
        hosting = bool(device and state in ('activated', 'activating'))
        drops = bool(device and not hosting and device['connected']
                     and device['uuid'] != (record['uuid'] if record else ''))
        return dict(available=bool(devices), supported=device is not None,
                    interface=device['interface'] if device else '', profileInterface=profile_interface,
                    radioOff=bool(device and device['state'] == 'unavailable' and not hosting),
                    configured=record is not None, uuid=record['uuid'] if record else '', ssid=ssid,
                    state=state, active=state == 'activated', dropsWifi=drops,
                    wifiConnection=device['connection'] if drops and device else '')

    def connection(self, request):
        remote = self.client.get_connection_by_uuid(str(request.get('uuid', '')))
        if remote is None or remote.get_connection_type() not in PHYSICAL:
            raise ValueError('That physical connection is no longer available')
        if str(remote.get_version_id()) != str(request.get('version')):
            raise ValueError('This connection changed elsewhere. Reload it before applying changes.')
        return remote

    def edited(self, remote, request):
        validate_edit(request)
        clone = self.NM.SimpleConnection.new_clone(remote)
        setting = clone.get_setting_connection()
        setting.props.autoconnect = request['autoconnect']
        setting.props.metered = request['metered']
        for family, config in [(4, clone.get_setting_ip4_config()), (6, clone.get_setting_ip6_config())]:
            if config is None or config.props.method not in ('auto', 'manual', 'disabled'):
                raise ValueError('Use the advanced editor for this connection type')
            data = request['ipv' + str(family)]
            preserve_auto_addresses = config.props.method == data['method'] == 'auto'
            config.props.method = data['method']
            # DHCP profiles may also contain static secondary addresses and a
            # gateway. They are not edited by the automatic-mode form.
            if not preserve_auto_addresses:
                config.clear_addresses()
            if data['method'] == 'manual':
                for ip in ip_values(data['addresses'], family, True):
                    config.add_address(self.NM.IPAddress.new(2 if family == 4 else 10,
                                                            str(ip.ip), ip.network.prefixlen))
            if not preserve_auto_addresses:
                config.props.gateway = data['gateway'].strip() or None if data['method'] == 'manual' else None
            config.clear_dns()
            if data['method'] != 'disabled':
                for ip in ip_values(data['dns'], family):
                    config.add_dns(str(ip))
            config.props.ignore_auto_dns = not data['autoDns']
        try:
            clone.verify()
        except Exception as error:
            raise ValueError('NetworkManager rejected these settings. Check addresses, gateways and DNS.') from error
        return clone

    def update(self, remote, clone, flags, version):
        # Keep the typed nested variants: unpack() would erase the signatures
        # of integers, byte arrays and the other variant-valued settings.
        args = self.GLib.Variant.new_tuple(
            clone.to_dbus(self.NM.ConnectionSerializationFlags.ALL),
            self.GLib.Variant('u', flags),
            self.GLib.Variant('a{sv}', {'version-id': self.GLib.Variant('t', int(version))}))
        self.call(remote.get_path(), CONNECTION, 'Update2', args)

    def checkpoint_exists(self, path):
        return isinstance(path, str) and _is_checkpoint(path) and any(
            checkpoint.get_path() == path for checkpoint in self.client.get_checkpoints())

    def rollback(self, checkpoint):
        result = self.call(ROOT, BUS, 'CheckpointRollback', '(o)', (checkpoint,))[0]
        if any(code != 0 for code in result.values()):
            raise ValueError('NetworkManager could not restore every device. Open the advanced editor.')

    def dispatch(self, request):
        action = request.get('action', 'snapshot')
        if action == 'snapshot':
            if getattr(self, 'client', None) is None:
                fast = snapshot_dbus()
                if fast is not None:
                    return fast
                self._ensure_nm()
            return self.snapshot()
        if action in ('vpn', 'hotspot'):
            return connection_action(action, request)
        self._ensure_nm()
        if action in ('confirm', 'rollback'):
            checkpoint = request.get('checkpoint')
            if not self.checkpoint_exists(checkpoint):
                raise ValueError('The trial expired or was already restored. Reload the connection.')
            if action == 'rollback':
                self.rollback(checkpoint)
                return {'message': 'Previous network settings restored'}
            try:
                remote = self.connection(request)
                self.call(remote.get_path(), CONNECTION, 'Save')
                self.call(ROOT, BUS, 'CheckpointDestroy', '(o)', (checkpoint,))
            except Exception:
                self.rollback(checkpoint)
                raise
            return {'message': 'Network settings saved'}
        if action != 'apply':
            raise ValueError('Unknown network operation')
        remote = self.connection(request)
        clone = self.edited(remote, request)
        active = self.active_for(remote.get_uuid())
        if not active:
            self.update(remote, clone, 1, request['version'])
            return {'message': 'Connection saved; it will apply when connected'}
        # NM.Device.get_path is the physical udev path on current libnm and
        # shadows NM.Object.get_path in GI. Checkpoints require D-Bus paths.
        devices = [self.NM.Object.get_path(d) for d in active.get_devices()]
        if not devices:
            raise ValueError('This connection has no active physical device')
        checkpoint = self.call(ROOT, BUS, 'CheckpointCreate', '(aouu)', (devices, 60, 0))[0]
        expires = int(time.time()) + 60
        try:
            # Persistent storage is unchanged until the user confirms. NM owns
            # the timeout even if this helper or Quickshell exits unexpectedly.
            self.update(remote, clone, 2, request['version'])
            activation = self.call(ROOT, BUS, 'ActivateConnection', '(ooo)',
                                   (remote.get_path(), devices[0], '/'))[0]
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline:
                state = self.call(activation, 'org.freedesktop.DBus.Properties', 'Get', '(ss)',
                                  (BUS + '.Connection.Active', 'State'))[0]
                if state == 2:
                    break
                if state == 4:
                    raise ValueError('The new settings could not connect; previous settings were restored')
                time.sleep(.2)
            else:
                raise ValueError('Connection timed out; previous settings were restored')
            updated = self.NM.Client.new(None).get_connection_by_uuid(remote.get_uuid())
            return dict(message='Check your connection, then keep or revert these settings',
                        checkpoint=checkpoint, expires=expires, uuid=remote.get_uuid(),
                        version=str(updated.get_version_id()))
        except Exception:
            self.rollback(checkpoint)
            raise
