#!/usr/bin/env python3
"""Exercise menu, preservation, argument dispatch and fail-closed downloads."""
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.events = self.root / 'events'
        self.configs = {p: self.root / (p + '.conf') for p in ('trojan', 'hysteria2')}
        self.source = (ROOT / 'install.sh').read_text()
        self.vless = self.root / 'vless.conf'
        self.source = self.source.replace('/etc/vless/config.json', str(self.vless))
        self.source = self.source.replace('/etc/systemd/system/vless.service', str(self.root / 'vless.service'))
        self.source = self.source.replace('/etc/trojan/server.json', str(self.configs['trojan']))
        self.source = self.source.replace('/etc/hysteria/config.yaml', str(self.configs['hysteria2']))
        self.source = self.source.replace('/var/lib/trojan-installer/state', str(self.root / 'trojan.state'))
        self.source = self.source.replace('/var/lib/hysteria2-installer/state', str(self.root / 'hysteria2.state'))
        self.source = self.source.replace('/run/lock/mofatizi-installer.lock', str(self.root / 'lock'))
        self.source = self.source.replace('[[ "$EUID" == 0 ]]', 'true')
        self.script = self.root / 'install.sh'
        self.script.write_text(self.source)
        self.mock = r'''
download_installer() {
  echo "download $1" >> "$EVENTS"
  [[ "${FAIL_DOWNLOAD:-}" != "$1" ]] || die 'download rejected'
  printf 'protocol=%q\n' "$1" > "$2"
  cat >> "$2" <<'CHILD'
set -e
printf 'run %s' "$protocol" >> "$EVENTS"
printf ' %s' "$@" >> "$EVENTS"
printf '\n' >> "$EVENTS"
if [[ " $* " == *' --password-file '* ]]; then
  while IFS= read -r password; do
    printf 'password %s %s\n' "$protocol" "$password" >> "$EVENTS"
  done <"${@: -1}"
elif [[ " $* " == *' --password-stdin '* ]]; then
  IFS= read -r password
  printf 'password %s %s\n' "$protocol" "$password" >> "$EVENTS"
fi
[[ "${FAIL_CHILD:-}" != "$protocol" ]]
CHILD
}
'''
        self.args = ['all', '--domain', 'proxy.example.com', '--email', 'admin@example.com']

    def run_script(self, args=None, body=None, ok=True, input=None, **env):
        args = self.args if args is None else args
        if body is None:
            body = self.mock + '\nmain "$@"'
        r = subprocess.run(['bash', '-c', 'source "$1"; shift; ' + body, 'test', str(self.script), *args],
                           env=dict(os.environ, EVENTS=str(self.events), **env), input=input, text=True, capture_output=True, timeout=10)
        self.assertEqual(r.returncode == 0, ok, r.stdout + r.stderr)
        return r

    def events_text(self):
        return self.events.read_text() if self.events.exists() else ''

    def test_all_passes_distinct_ports_domains_and_sequential_order(self):
        self.run_script(self.args + ['--trojan-port', '443', '--hysteria2-port', '8443', '--hysteria2-domain', 'hy2.example.com'])
        lines = self.events_text().splitlines()
        self.assertEqual(lines[:2], ['download trojan', 'download hysteria2'])
        self.assertIn('run trojan install --domain proxy.example.com --email admin@example.com --port 443', lines[2])
        self.assertIn('run hysteria2 install --domain hy2.example.com --email admin@example.com --port 8443', lines[3])

    def test_existing_protocol_preserved_in_both_orders(self):
        for existing, missing in [('trojan', 'hysteria2'), ('hysteria2', 'trojan')]:
            with self.subTest(existing=existing):
                for p in self.configs.values(): p.unlink(missing_ok=True)
                self.events.unlink(missing_ok=True)
                self.configs[existing].write_text('existing-domain/password/port')
                r = self.run_script()
                self.assertIn(f'SKIP {existing}', r.stdout)
                self.assertNotIn(f'run {existing}', self.events_text())
                self.assertIn(f'run {missing}', self.events_text())
                self.assertEqual(self.configs[existing].read_text(), 'existing-domain/password/port')

    def test_webroot_default_and_override_are_passed_to_children(self):
        common = self.root / 'website'
        hy2 = self.root / 'second site'
        common.mkdir()
        hy2.mkdir()
        self.run_script(self.args + ['--acme-webroot', str(common), '--hysteria2-acme-webroot', str(hy2)])
        lines = self.events_text().splitlines()
        self.assertIn('--acme-webroot ' + str(common), next(x for x in lines if x.startswith('run trojan')))
        self.assertIn('--acme-webroot ' + str(hy2), next(x for x in lines if x.startswith('run hysteria2')))

    def test_recover_only_failed_hy2_preserves_existing_trojan(self):
        self.configs['trojan'].write_text('legacy-config')
        self.configs['hysteria2'].write_text('official-sample-after-failure')
        r = self.run_script(['hysteria2'])
        self.assertIn('--reinstall', r.stdout)
        self.assertEqual(self.events_text(), '')
        self.run_script(['hysteria2', '--domain', 'hy2.example.com', '--email', 'admin@example.com',
                         '--port', '8443', '--reinstall', '--yes'])
        self.assertIn('run hysteria2', self.events_text())
        self.assertNotIn('run trojan', self.events_text())
        self.assertEqual(self.configs['trojan'].read_text(), 'legacy-config')

    def test_yes_alone_does_not_replace_existing_and_no_identity_needed_when_all_installed(self):
        for path in self.configs.values(): path.write_text('keep')
        self.run_script(['all', '--yes'])
        self.assertEqual(self.events_text(), '')
        self.run_script(self.args + ['--reinstall', '--yes'])
        self.assertIn('--yes', self.events_text())
        self.assertIn('run trojan', self.events_text())
        self.assertIn('run hysteria2', self.events_text())

    def test_menu_maps_all_five_choices(self):
        for choice, expected in [('1', 'all'), ('2', 'trojan'), ('3', 'hysteria2'), ('hy2', 'hysteria2'), ('4', 'vless'), ('5', 'all')]:
            self.run_script([], body='prompt() { printf -v "$1" %s "$CHOICE"; }; choose_protocol; [[ "$TARGET" == "$EXPECTED" ]]', CHOICE=choice, EXPECTED=expected)
        self.run_script([], body='prompt() { printf -v "$1" %s 6; }; choose_protocol', ok=False)

    def test_vless_no_acme_and_no_password(self):
        uid = '2f08c523-826d-4e8f-9c42-5abb0f703bc7'
        result = self.run_script(['vless', 'node.example.com', '--add-uuid', uid])
        self.assertEqual(self.events_text().splitlines(), ['download vless',
                         f'run vless install --domain node.example.com --port 443 --add-uuid {uid}'])
        self.assertNotIn(uid, result.stdout + result.stderr)
        self.events.unlink()
        self.run_script(['vless', '192.0.2.1', '--port', '8443'])
        self.assertIn('install --domain 192.0.2.1 --port 8443', self.events_text())
        self.vless.touch()
        for args, expected in [(['vless', '--port', '443'], 'install --port 443'),
                               (['reinstall', 'vless', '--yes'], 'reinstall --yes'),
                               (['check', 'vless'], 'check'), (['add-user', 'vless'], 'add-user'),
                               (['passwords', 'vless'], 'passwords'), (['uninstall', 'vless', '--yes'], 'uninstall --yes')]:
            self.events.unlink()
            self.run_script(args)
            self.assertEqual(self.events_text().splitlines(), ['download vless', 'run vless ' + expected])

    def test_vless_preflight_errors(self):
        for args in [['vless', 'node.example.com', '--add-pass', '001234'], ['vless', 'bad/name'], ['vless', '999.0.0.1'],
                     ['vless', 'node.example.com', '--add-uuid', 'bad'], ['vless', '--port', '0', '--domain', 'proxy.example.com'],
                     ['reinstall', 'vless', 'proxy.example.com'], ['uninstall', 'vless'], ['add-user', 'all'],
                     self.args + ['--vless-port', '443'], self.args + ['--with-vless', '--trojan-port', '443', '--vless-port', '443'],
                     self.args + ['--with-vless', '--hysteria2-https-port', '8443'],
                     self.args + ['--with-vless', '--trojan-port', '8443', '--vless-port', '08443']]:
            with self.subTest(args=args):
                self.run_script(args, ok=False)
                self.assertFalse(self.events.exists())

    def test_optional_triple_install_and_credential_isolation(self):
        uid = '2f08c523-826d-4e8f-9c42-5abb0f703bc7'
        args = self.args + ['--with-vless', '--hy2-port', '8443', '--add-pass', '001234', '--add-uuid', uid]
        self.run_script(args, ok=False, FAIL_DOWNLOAD='vless')
        self.assertNotIn('run ', self.events_text())
        self.events.unlink()
        self.run_script(args)
        events = self.events_text().splitlines()
        self.assertEqual(events[:3], ['download trojan', 'download hysteria2', 'download vless'])
        self.assertEqual(events[-1], f'run vless install --domain proxy.example.com --port 8443 --add-uuid {uid}')
        self.assertNotIn(uid, ' '.join(events[:-1]))
        self.assertEqual(self.events_text().count('001234'), 2)
        for path in self.configs.values():
            path.touch()
        self.events.unlink()
        self.configs['trojan'].write_text('{"local_port": 443}')
        self.run_script(self.args + ['--with-vless', '--vless-port', '9443'])
        self.assertEqual(self.events_text().splitlines(), ['download vless',
                         'run vless install --domain proxy.example.com --port 9443'])
        self.vless.touch()
        self.events.unlink()
        self.run_script(args)
        self.assertFalse(self.events.exists())

    def test_fresh_single_and_combined_default_ports(self):
        for name, protocol in [('trojan', 'trojan'), ('hy2', 'hysteria2'), ('vless', 'vless')]:
            args = [name, 'node.example.com']
            if name != 'vless':
                args.append('admin@example.com')
            plan = self.run_script(args + ['--dry-run']).stdout
            self.assertIn(f'INSTALL {protocol}: domain=node.example.com port=443', plan)
        self.assertFalse(self.events.exists())
        for extra, tcp, vless in [([], 443, 8443), (['--trojan-port', '8443'], 8443, 443),
                                  (['--vless-port', '0443'], 8443, 443),
                                  (['--vless-port', '9443'], 443, 9443)]:
            self.events.unlink(missing_ok=True)
            self.run_script(self.args + ['--with-vless'] + extra)
            events = self.events_text().splitlines()
            for protocol, port in [('trojan', tcp), ('hysteria2', 443), ('vless', vless)]:
                line = next(line for line in events if line.startswith('run ' + protocol + ' '))
                self.assertIn('--port ' + str(port), line)

    def test_combined_install_preserves_the_first_tcp_listener(self):
        for installed, missing, path, key in [('trojan', 'vless', self.configs['trojan'], 'local_port'),
                                              ('vless', 'trojan', self.vless, 'port')]:
            for port, other in [(443, 8443), (8443, 443)]:
                with self.subTest(installed=installed, port=port):
                    before = json.dumps({key: port, 'secret': 'never-print-this'})
                    path.write_text(before)
                    self.events.unlink(missing_ok=True)
                    self.run_script(self.args + ['--with-vless', '--' + missing + '-port', str(port)], ok=False)
                    self.assertFalse(self.events.exists())
                    result = self.run_script(self.args + ['--with-vless'])
                    self.assertNotIn('never-print-this', result.stdout + result.stderr)
                    self.assertNotIn('run ' + installed, self.events_text())
                    line = next(line for line in self.events_text().splitlines() if line.startswith('run ' + missing))
                    self.assertIn('--port ' + str(other), line)
                    self.assertEqual(path.read_text(), before)
                    path.unlink()
        self.vless.write_text('{"port": 443}')
        self.events.unlink()
        self.run_script(self.args)
        self.assertNotIn('run vless', self.events_text())
        self.assertIn('--port 8443', self.events_text())

    def test_aggregate_management_includes_installed_vless(self):
        self.vless.touch()
        for action in ['check', 'passwords', 'uninstall']:
            self.events.unlink(missing_ok=True)
            extra = ['--yes'] if action == 'uninstall' else []
            self.run_script([action, 'all', *extra])
            self.assertEqual(self.events_text().splitlines(), ['download vless',
                             ' '.join(['run', 'vless', action, *extra])])
        for path in self.configs.values():
            path.touch()
        self.events.unlink()
        self.run_script(['uninstall', 'all', '--yes'])
        self.assertEqual(self.events_text().count(' uninstall --yes'), 3)
        self.events.unlink()
        self.run_script(['add-password', 'all', '--add-pass', '001234'])
        self.assertNotIn('vless', self.events_text())

    def test_menu_all_can_reuse_first_domain(self):
        body = self.mock + r'''
prompt() {
  case "$1" in
    choice) choice=1 ;;
    value) [[ "$2" == trojan* ]] && value=proxy.example.com || value="" ;;
    EMAIL) EMAIL=admin@example.com ;;
    *) exit 99 ;;
  esac
}
main
'''
        self.run_script([], body=body)
        self.assertEqual(self.events_text().count('--domain proxy.example.com --email admin@example.com'), 2)

    def test_dual_short_form_shared_credentials_and_hy2_overrides(self):
        args = ['all', 'proxy.example.com', 'admin@example.com', '--add-pass', '001234,abc789']
        for extra, domain, port in [([], 'proxy.example.com', 443),
                                    (['--hy2-domain', 'udp.example.com', '--hy2-port', '8443'], 'udp.example.com', 8443)]:
            self.events.unlink(missing_ok=True)
            result = self.run_script(args + extra)
            events = self.events_text()
            self.assertIn('run trojan install --domain proxy.example.com --email admin@example.com --port 443', events)
            self.assertIn(f'run hysteria2 install --domain {domain} --email admin@example.com --port {port}', events)
            self.assertEqual(events.count('--non-interactive'), 2)
            self.assertNotIn('001234', result.stdout + result.stderr)
            for protocol in self.configs:
                self.assertIn(f'password {protocol} 001234', events)
                self.assertIn(f'password {protocol} abc789', events)
            self.assertIn('/root/hysteria2-' + domain + '.txt', result.stdout)
        self.events.unlink()
        self.configs['trojan'].write_text('keep')
        self.run_script(args)
        self.assertNotIn('trojan', self.events_text())
        self.assertIn('password hysteria2 001234', self.events_text())
        self.assertEqual(self.configs['trojan'].read_text(), 'keep')

    def test_manage_both_protocols_without_reinstall(self):
        self.run_script(['passwords', 'all'], ok=False)
        self.configs['trojan'].write_text('keep')
        self.run_script(['add-password', 'all', '--add-pass', '001234'], ok=False)
        self.assertFalse(self.events.exists())
        self.run_script(['passwords', 'all'])
        self.assertIn('run trojan passwords', self.events_text())
        self.assertNotIn('hysteria2', self.events_text())
        self.events.unlink()
        self.configs['hysteria2'].write_text('keep')
        file = self.root / 'import'
        file.write_text('001234\nabc789\n')
        for extra in [['--password-file', str(file)], ['--add-pass', '001234,abc789']]:
            self.run_script(['add-password', 'all'] + extra)
            self.run_script(['passwords', 'all'])
            for protocol in self.configs:
                self.assertIn(f'run {protocol} passwords\n', self.events_text())
                self.assertIn(f'run {protocol} add-password', self.events_text())
                self.assertIn(f'password {protocol} 001234', self.events_text())
            self.assertNotIn(' install ', self.events_text())
            self.events.unlink()
        for args in [['passwords', 'all', '--add-pass', '001234'], ['check', 'all', '--hy2-port', '8443'],
                     ['add-password', 'all', '--trojan-password-file', str(file)],
                     ['trojan', '--hy2-port', '8443'], ['set-port', 'all', '--trojan-port', '443']]:
            self.run_script(args, ok=False)
            self.assertFalse(self.events.exists())

    def test_check_both_continues_after_failure_and_never_runs_install(self):
        for config in self.configs.values():
            config.write_text('keep')
        body = self.mock + r'''
check_service() {
  echo "check $2" >>"$EVENTS"
  [[ "$2" != trojan ]]
}
main "$@"
'''
        result = self.run_script(['check', 'all'], body=body, ok=False)
        self.assertIn('Checks failed: trojan', result.stderr)
        self.assertIn('check trojan\ncheck hysteria2', self.events_text())
        self.assertNotIn('run ', self.events_text())

    def test_check_identifies_failed_stage_without_printing_client_log(self):
        self.configs['trojan'].write_text('keep')
        body = r'''
download_installer() {
  cat >"$2" <<'CHILD'
STATE_FILE=/dev/null
RENEW_SCRIPT=/dev/null
SERVICE=trojan.service
die() { echo "$*" >&2; exit 1; }
info() { echo "$*"; }
systemctl() { [[ "$1" == is-active ]]; }
valid_domain() { [[ "$1" == proxy.example.com ]]; }
load_installed_port() { PORT=443; }
port_ready() { :; }
timeout() { [[ "$STAGE" != tls ]]; }
installed_passwords() { echo hidden-test-value; }
validate_passwords() { PASSWORDS=("$@"); }
local_selftest() { echo "$PASSWORD" >&2; return 1; }
curl() { [[ "$STAGE" == proxy ]] && echo 204 || echo 503; }
CHILD
}
main "$@"
'''
        for stage, message in [('tls', 'TLS 握手失败'), ('proxy', '密码 #1'), ('outbound', 'HTTP 503')]:
            r = self.run_script(['check', 'trojan', '--domain', 'proxy.example.com'], body=body,
                                ok=False, STAGE=stage)
            self.assertIn(message, r.stderr)
            self.assertNotIn('hidden-test-value', r.stderr + r.stdout)

    def test_phone_check_matches_only_its_url_and_requires_local_log(self):
        self.configs['trojan'].write_text('keep')
        body = r'''
download_installer() {
  cat >"$2" <<'CHILD'
STATE_FILE=/dev/null
RENEW_SCRIPT=/dev/null
SERVICE=trojan.service
FALLBACK_SERVICE=trojan-fallback.service
die() { echo "$*" >&2; exit 1; }
info() { echo "$*"; }
systemctl() { [[ "$1" == is-active ]]; }
valid_domain() { [[ "$1" == proxy.example.com ]]; }
load_installed_port() { PORT=8443; }
port_ready() { :; }
timeout() { [[ "$*" == *"-alpn h2,http/1.1"* ]]; }
sleep() { :; }
openssl() { echo bbad1234; }
curl() {
  [[ "${@: -1}" == https://proxy.example.com:8443/?mft=bbad1234-local ]] || return 22
  echo 200
}
journalctl() {
  echo '127.0.0.1 - - [16/Dec/2026 13:33:40] "GET /?mft=unrelated HTTP/1.1" 200 -'
  if [[ "$EVENT" != missing ]]; then
    echo '127.0.0.1 - - [16/Dec/2026 13:33:40] "GET /?mft=bbad1234-local HTTP/1.1" 200 -'
  fi
  if [[ "$EVENT" == found ]]; then
    echo '127.0.0.1 - - [16/Dec/2026 13:33:41] "GET /?mft=bbad1234 HTTP/1.1" 200 -'
  fi
}
installed_passwords() { exit 99; }
CHILD
}
main "$@"
'''
        for event, expected in [('found', '服务端记录 HTTP 200'), ('missing', '无法验证网页日志'),
                                ('timeout', '未看到本次手机测试')]:
            r = self.run_script(['check', 'trojan', '--domain', 'proxy.example.com', '--phone'],
                                body=body, ok=event == 'found', EVENT=event)
            self.assertIn(expected, r.stdout + r.stderr)
            self.assertNotIn('127.0.0.1', r.stdout + r.stderr)
        for args in [['check', 'hy2', '--phone'], ['trojan', '--phone'], ['check', 'all', '--phone']]:
            self.run_script(args, ok=False)

    def test_dry_run_has_no_downloads_or_mutations(self):
        self.run_script(self.args + ['--dry-run'])
        self.assertFalse(self.events.exists())
        self.assertFalse((self.root / 'lock').exists())

    def test_stdin_password_preserved_without_password_in_arguments(self):
        args = ['trojan', '--domain', 'proxy.example.com', '--email', 'admin@example.com', '--port', '8443', '--password-stdin']
        secret = 'original-password_123'
        r = self.run_script(args, input=secret + '\n')
        lines = self.events_text().splitlines()
        self.assertNotIn(secret, r.stdout + r.stderr)
        self.assertNotIn(secret, next(x for x in lines if x.startswith('run ')))
        self.assertIn('password trojan ' + secret, lines)
        self.run_script(args, ok=False, input='\n')

    def test_short_install_and_legacy_password(self):
        args = ['trojan', 'Proxy.Example.com', 'admin@example.com', '--password-stdin']
        result = self.run_script(args, input='001234')
        self.assertIn('run trojan install --domain proxy.example.com --email admin@example.com --port 443', self.events_text())
        self.assertIn('password trojan 001234', self.events_text())
        self.assertNotIn('001234', result.stdout + result.stderr)
        self.run_script(['hy2', 'hy.example.com', 'admin@example.com', '--dry-run'])
        self.run_script(['hy2', '--domain', 'hy.example.com', '--email', 'admin@example.com',
                         '--hysteria2-version', '2.13.0'])
        self.assertIn('--version v2.13.0', self.events_text())

    def test_short_form_csv_and_repeated_install(self):
        args = ['trojan', 'proxy.example.com', 'admin@example.com']
        for value in ('', 'abc789,', 'a,b,c', ',123456', 'abc789,,001234', 'abc789\n001234'):
            self.run_script(args + ['--add-pass', value], ok=False)
        self.assertFalse(self.events.exists())
        self.run_script(args)
        self.assertIn('--port 443 --version latest --non-interactive', self.events_text())
        self.assertNotIn('password', self.events_text())
        for existing in (False, True):
            self.events.unlink()
            if existing:
                self.configs['trojan'].write_text('legacy')
            result = self.run_script(args + ['--add-pass', '001234,abc789'])
            events = self.events_text()
            action = 'add-password' if existing else 'install'
            self.assertIn('run trojan ' + action, events)
            for value in ('001234', 'abc789'):
                self.assertIn('password trojan ' + value, events)
                self.assertNotIn(value, result.stdout + result.stderr)
                self.assertNotIn(value, next(x for x in events.splitlines() if x.startswith('run ')))
        self.run_script(args)
        self.assertIn('run trojan passwords', self.events_text())

    def test_explicit_port_uses_installed_credentials_and_does_not_reinstall(self):
        for protocol, config in self.configs.items():
            config.write_text("legacy")
            self.run_script([protocol, "--port", "443"])
            self.assertIn(f"run {protocol} set-port --port 443", self.events_text())
            self.run_script([protocol, "proxy.example.com", "a@example.com",
                             "--port", "8443", "--add-pass", "001234"])
            self.assertIn(f"run {protocol} set-port --port 8443 --password-stdin", self.events_text())
            self.run_script([protocol, "--port", "0"], ok=False)
        self.run_script(["trojan", "--port", "80"], ok=False)
        self.assertNotIn(" install ", self.events_text())
        self.assertNotIn("--domain", self.events_text())

    def test_uninstall_requires_target_and_confirmation_and_reinstall_bypasses_refresh(self):
        for path in self.configs.values():
            path.write_text("legacy")
        self.run_script(["uninstall", "trojan"], ok=False)
        self.run_script(["uninstall", "--yes"], ok=False)
        self.run_script(["uninstall", "trojan", "--yes", "--port", "443"], ok=False)
        self.run_script(["uninstall", "all", "--dry-run"])
        self.assertFalse(self.events.exists())
        self.run_script(["uninstall", "trojan", "--yes"])
        self.assertIn("run trojan uninstall --yes", self.events_text())
        self.assertNotIn("hysteria2", self.events_text())
        self.events.unlink()
        self.run_script(["reinstall", "trojan", "proxy.example.com", "a@example.com", "--port", "443", "--yes"])
        self.assertIn("run trojan install --domain proxy.example.com --email a@example.com --port 443", self.events_text())
        self.assertIn("--yes", self.events_text())
        self.assertNotIn("set-port", self.events_text())
        self.events.unlink()
        self.run_script(["uninstall", "all", "--yes"])
        self.assertIn("run trojan uninstall --yes", self.events_text())
        self.assertIn("run hysteria2 uninstall --yes", self.events_text())

    def test_uninstall_finds_managed_remnants_but_skips_absent_protocols(self):
        self.run_script(['uninstall', 'all', '--yes'])
        self.assertFalse(self.events.exists())
        for protocol, alias, other in [('trojan', 'trojan', 'hysteria2'), ('hysteria2', 'hy2', 'trojan')]:
            with self.subTest(protocol=protocol):
                state = self.root / (protocol + '.state')
                state.write_text('state_version=2\ndomain=proxy.example.com\n')
                self.configs[other].write_text('preserve')
                broken = self.run_script(['check', 'all'], ok=False)
                self.assertIn('Incomplete ' + protocol, broken.stderr)
                plan = self.run_script(['uninstall', alias, '--dry-run'])
                self.assertIn('uninstall ' + protocol, plan.stdout)
                self.assertFalse(self.events.exists())
                self.run_script(['uninstall', alias, '--yes'])
                self.assertEqual(self.events_text().splitlines(),
                                 ['download ' + protocol, 'run ' + protocol + ' uninstall --yes'])
                self.events.unlink()
                self.configs[other].unlink()
                self.run_script(['uninstall', 'all', '--yes'])
                self.assertNotIn(other, self.events_text())
                self.assertIn('run ' + protocol + ' uninstall --yes', self.events_text())
                self.events.unlink()
                state.write_text('unrecognized state\n')
                self.run_script(['uninstall', 'all', '--yes'])
                self.assertFalse(self.events.exists())
                state.unlink()

    def test_uninstall_all_with_only_one_config_and_after_cleanup(self):
        for protocol in self.configs:
            self.configs[protocol].write_text('installed')
            self.run_script(['uninstall', 'all', '--yes'])
            self.assertEqual(self.events_text().splitlines(),
                             ['download ' + protocol, 'run ' + protocol + ' uninstall --yes'])
            self.events.unlink()
            self.configs[protocol].unlink()
            self.run_script(['uninstall', 'all', '--yes'])
            self.assertFalse(self.events.exists())

    def test_management_and_multiline_passwords(self):
        path = self.root / 'import file'
        path.write_bytes(b'001234\r\nfoobar')
        args = ['add-password', 'trojan', '--password-file', str(path)]
        self.run_script(args, ok=False)
        self.configs['trojan'].write_text('legacy')
        result = self.run_script(args)
        self.assertIn('run trojan add-password --password-file', self.events_text())
        self.assertNotIn('001234', result.stdout + result.stderr)
        for value in ('001234', 'foobar'):
            self.assertIn(f'password trojan {value}', self.events_text())
        self.run_script(['passwords', 'trojan'])
        self.assertIn('run trojan passwords', self.events_text())
        self.assertNotIn('--domain', self.events_text())
        self.assertNotIn('hysteria2', self.events_text())
        self.assertEqual(self.configs['trojan'].read_text(), 'legacy')

    def test_invalid_import_prevents_partial_install(self):
        path = self.root / 'invalid'
        for data in (b'001234\nbad', b'12345', b'123456\0abc', b''):
            path.write_bytes(data)
            self.run_script(self.args + ['--hysteria2-password-file', str(path)], ok=False)
        self.run_script(['trojan', '--hysteria2-password-file', str(path)], ok=False)
        self.run_script(['hy2', '--add-pass', '001234', '--password-stdin'], ok=False)
        self.run_script(['add-password', 'all'], ok=False)
        self.assertFalse(self.events.exists())

    def test_distinct_password_files_for_all(self):
        files = {}
        for protocol in self.configs:
            path = self.root / (protocol + '.password')
            path.write_text(protocol + '-old-password\n')
            files[protocol] = str(path)
        self.run_script(self.args + ['--trojan-password-file', files['trojan'], '--hysteria2-password-file', files['hysteria2']])
        for protocol in files:
            self.assertIn(f'password {protocol} {protocol}-old-password', self.events_text())

    def test_invalid_parameters_stop_before_any_download(self):
        for extra in [['--port', '8443'], ['--password-stdin'], ['--trojan-port', '80'], ['--hysteria2-port', '0'],
                      ['--hysteria2-https-port', '443'], ['--hysteria2-https-port', '80'], ['--unknown'],
                      ['--acme-webroot', 'relative/path'], ['--acme-webroot', str(self.root / 'absent')],
                      ['--trojan-domain', 'bad;domain'], ['--hysteria2-version', 'v1.0.0']]:
            with self.subTest(extra=extra):
                self.run_script(self.args + extra, ok=False)
                self.assertFalse(self.events.exists())

    def test_all_downloads_checked_before_first_install(self):
        self.run_script(ok=False, FAIL_DOWNLOAD='hysteria2')
        self.assertNotIn('run ', self.events_text())

    def test_partial_failure_returns_nonzero_and_retains_first_service(self):
        r = self.run_script(ok=False, FAIL_CHILD='hysteria2')
        self.assertIn('Completed: trojan', r.stderr)
        self.assertIn('retry only hysteria2 with --reinstall', r.stderr)
        self.assertEqual(self.events_text().count('run trojan'), 1)
        self.assertNotIn('uninstall', self.events_text())

    def test_real_checksum_verification_rejects_corruption(self):
        payload = self.root / 'payload'
        payload.write_text('#!/bin/bash\necho safe\n')
        digest = hashlib.sha256(payload.read_bytes()).hexdigest()
        import re
        source = re.sub(r'declare -Ar REVISIONS=.*', 'declare -Ar REVISIONS=([trojan]=' + 'a'*40 + ' [hysteria2]=' + 'a'*40 + ')', self.source)
        source = re.sub(r'declare -Ar CHECKSUMS=.*', f'declare -Ar CHECKSUMS=([trojan]={digest} [hysteria2]={digest})', source)
        self.script.write_text(source)
        body = 'curl() { cp "$PAYLOAD" "${@: -1}"; }; download_installer trojan "$DEST"'
        self.run_script([], body=body, PAYLOAD=str(payload), DEST=str(self.root / 'download'))
        payload.write_text('#!/bin/bash\necho altered\n')
        self.run_script([], body=body, ok=False, PAYLOAD=str(payload), DEST=str(self.root / 'download'))

if __name__ == '__main__':
    unittest.main(verbosity=2)
