import hashlib
import json
import os
import pathlib
import stat
import subprocess
import io
import tarfile
import tempfile
import unittest

BASE = pathlib.Path(__file__).resolve().parents[1]
INSTALL = BASE / 'releases/install.sh'


class DsmInstallTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='mshell-wifi-test-')
        self.addCleanup(self.tmp.cleanup)
        self.root = pathlib.Path(self.tmp.name) / 'root'
        (self.root / 'usr').mkdir(parents=True)
        (self.root / 'etc.defaults').mkdir()
        self.version = self.root / 'etc.defaults/VERSION'
        self.version.write_text('majorversion="7"\n')
        self.config = pathlib.Path(self.tmp.name) / 'wifi.conf'
        self.config.write_text('network={\n ssid=74657374\n psk=' + 'a' * 64 + '\n}\n')
        self.env = dict(os.environ, TMPROOT=str(self.root),
                        MSHELL_WIFI_ADDON=str(BASE / 'releases'),
                        MSHELL_WIFI_CONFIG=str(self.config))

    def run_install(self, event='late'):
        return subprocess.run(['sh', str(INSTALL), event], env=self.env,
                              capture_output=True, text=True)

    def test_dsm7_stages_root_only_config_and_service(self):
        result = self.run_install()
        self.assertEqual(result.returncode, 0, result.stderr)
        app = self.root / 'usr/local/libexec/mshell-wifi'
        config = app / 'wpa.conf'
        self.assertEqual(config.read_bytes(), self.config.read_bytes())
        self.assertEqual(stat.S_IMODE(config.stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(app.stat().st_mode), 0o700)
        unit = self.root / 'usr/lib/systemd/system/mshell-wifi.service'
        self.assertIn('wifi-dsm-connect.sh', unit.read_text())
        self.assertNotIn('a' * 64, unit.read_text())
        wants = self.root / 'usr/lib/systemd/system/multi-user.target.wants/mshell-wifi.service'
        self.assertTrue(wants.is_symlink())
        self.assertEqual(self.run_install().returncode, 0)
        self.config.unlink()
        self.assertEqual(self.run_install().returncode, 0)
        self.assertFalse(unit.exists())
        self.assertFalse(wants.exists())
        self.assertFalse(config.exists())

    def test_dsm6_and_missing_config_do_not_stage_service(self):
        self.version.write_text('majorversion="6"\n')
        self.assertEqual(self.run_install().returncode, 0)
        self.assertFalse((self.root / 'usr/local/libexec/mshell-wifi').exists())
        self.version.write_text('majorversion="7"\n')
        self.config.unlink()
        self.assertEqual(self.run_install().returncode, 0)
        self.assertFalse((self.root / 'usr/local/libexec/mshell-wifi').exists())

    def test_manifest_hashes_and_events(self):
        recipe = json.loads((BASE / 'recipes/universal.json').read_text())
        self.assertEqual(recipe['scripts']['on_rcExit'], 'install.sh')
        self.assertEqual(recipe['scripts']['on_os_load'], 'install.sh')
        for item in recipe['files']:
            path = BASE / ('licenses' if item['name'] == 'rr-wireless-MIT.txt' else 'releases') / item['name']
            self.assertEqual(hashlib.sha256(path.read_bytes()).hexdigest(), item['sha256'])

    def test_junior_dhcp_fallback_conditions(self):
        source = (BASE / 'releases/wifi-connect.sh').read_text()
        start = source.index('            if [ "$state" = COMPLETED ] && [ "$dhcp_attempted" -eq 0 ]; then')
        end = source.index('            if ! kill -0 "$wpa_pid"', start)
        block = source[start:end]
        helper_start = source.index('dhcp_manager_active() {')
        helper_end = source.index('\n}', helper_start) + 2
        helper = source[helper_start:helper_end]
        client = pathlib.Path(self.tmp.name) / 'udhcpc'
        marker = pathlib.Path(self.tmp.name) / 'started'
        client.write_text('#!/bin/sh\nprintf "%s\\n" "$*" > "$MARKER"\n')
        client.chmod(0o755)
        route = pathlib.Path(self.tmp.name) / 'route'
        route.write_text('Iface Destination Gateway Flags\n')
        script = '''
state=COMPLETED; dhcp_attempted=0; dhcp_status=not-started; iface=eth80
runtime=$TEST_RUNTIME; udhcpc_bin=$TEST_CLIENT; route_file=$TEST_ROUTE
sleep() { :; }
log() { :; }
ps() { printf '%s\\n' "$TEST_PS"; }
ip() { printf '%s\\n' "$TEST_IP"; }
''' + helper + '\n' + block + '\nprintf "status=%s\\n" "$dhcp_status"\n'
        env = dict(self.env, TEST_RUNTIME=self.tmp.name, TEST_CLIENT=str(client),
                   TEST_ROUTE=str(route), MARKER=str(marker), TEST_PS='', TEST_IP='')
        result = subprocess.run(['sh', '-c', script], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('status=started', result.stdout)
        self.assertIn('-i eth80', marker.read_text())
        marker.unlink()
        env['TEST_PS'] = '101 root udhcpc -i eth80'
        result = subprocess.run(['sh', '-c', script], env=env, capture_output=True, text=True)
        self.assertIn('status=existing-client', result.stdout)
        self.assertFalse(marker.exists())
        env['TEST_PS'] = '101 root /sbin/udhcpc -i eth0 -p /etc/dhcpc/dhcpcd-eth0.pid -b'
        result = subprocess.run(['sh', '-c', script], env=env, capture_output=True, text=True)
        self.assertIn('status=started', result.stdout)
        self.assertTrue(marker.exists())
        marker.unlink()
        env['TEST_PS'] = ''
        route.write_text('Iface Destination Gateway Flags\neth0 00000000 012DA8C0 0003\n')
        result = subprocess.run(['sh', '-c', script], env=env, capture_output=True, text=True)
        self.assertIn('status=other-default-route', result.stdout)
        self.assertFalse(marker.exists())
        env['TEST_IP'] = '    inet 192.168.45.191/24 scope global eth80'
        result = subprocess.run(['sh', '-c', script], env=env, capture_output=True, text=True)
        self.assertIn('status=address-already-present', result.stdout)
        self.assertFalse(marker.exists())

    def test_dsm_reconnect_runtime(self):
        work = pathlib.Path(self.tmp.name)
        app = work / 'app'
        app.mkdir()
        (app / 'wpa.conf').write_bytes(self.config.read_bytes())
        archive = app / 'wifi-tools.tgz'
        members = {
            'lib/ld-musl-x86_64.so.1': '#!/bin/sh\nshift 2\nexec "$@"\n',
            'bin/wpa_supplicant': '#!/bin/sh\necho called > "$TEST_WPA"\n',
            'bin/wpa_cli': '#!/bin/sh\necho "wpa_state=${TEST_STATE:-COMPLETED}"\n',
        }
        with tarfile.open(archive, 'w:gz') as tar:
            for name, value in members.items():
                data = value.encode()
                info = tarfile.TarInfo(name)
                info.mode = 0o755
                info.size = len(data)
                tar.addfile(info, io.BytesIO(data))
        bindir = work / 'bin'
        bindir.mkdir()
        for name, code in {
            'ip': '#!/bin/sh\n[ "$1" != "-4" ] || printf "%s\\n" "$TEST_IP"\nexit 0\n',
            'ps': '#!/bin/sh\nprintf "%s\\n" "$TEST_PS"\n',
            'sleep': '#!/bin/sh\nexit 0\n',
            'logger': '#!/bin/sh\nexit 0\n',
            'synonet': '#!/bin/sh\nprintf "%s\\n" "$*" > "$TEST_DHCP"\n',
        }.items():
            path = bindir / name
            path.write_text(code)
            path.chmod(0o755)
        sysnet = work / 'sysnet/eth80/phy80211'
        sysnet.mkdir(parents=True)
        env = dict(self.env, PATH=str(bindir) + ':' + os.environ['PATH'],
                   MSHELL_WIFI_APP=str(app), MSHELL_WIFI_SYSNET=str(sysnet.parent.parent),
                   MSHELL_WIFI_RUN=str(work / 'runtime'),
                   MSHELL_WIFI_SYNONET=str(bindir / 'synonet'),
                   MSHELL_WIFI_ROUTE_FILE=str(work / 'route'),
                   TEST_WPA=str(work / 'wpa-called'), TEST_DHCP=str(work / 'dhcp-called'),
                   TEST_IP='', TEST_PS='')
        (work / 'route').write_text('Iface Destination Gateway Flags\n')
        script = BASE / 'releases/wifi-dsm-connect.sh'
        result = subprocess.run(['sh', str(script)], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((work / 'dhcp-called').read_text().strip(), '--dhcp eth80')
        self.assertEqual(stat.S_IMODE((work / 'runtime/wpa.conf').stat().st_mode), 0o600)
        (work / 'dhcp-called').unlink()
        env['TEST_PS'] = '14738 root /sbin/udhcpc -i eth80 -p /etc/dhcpc/dhcpcd-eth80.pid -b'
        result = subprocess.run(['sh', str(script)], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((work / 'dhcp-called').exists())
        env['TEST_PS'] = ''
        env['TEST_IP'] = '    inet 192.168.45.191/24 scope global eth80'
        result = subprocess.run(['sh', str(script)], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((work / 'dhcp-called').exists())
        (work / 'route').write_text('Iface Destination Gateway Flags\neth0 00000000 012DA8C0 0003\n')
        env['TEST_IP'] = ''
        result = subprocess.run(['sh', str(script)], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((work / 'dhcp-called').exists())
        (work / 'route').write_text('Iface Destination Gateway Flags\n')
        env['TEST_IP'] = ''
        env['TEST_STATE'] = 'DISCONNECTED'
        result = subprocess.run(['sh', str(script)], env=env, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((work / 'dhcp-called').exists())


if __name__ == '__main__':
    unittest.main()
