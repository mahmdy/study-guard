"""StudyGuard admin helper (run elevated on the laptop).
  make-cert [--ip 192.168.1.150]         create the dashboard's self-signed HTTPS certificate (default: this computer's address)
  set-password NAME [--display TEXT]     create/change a dashboard login (password typed at a hidden prompt)
  list-users                             show dashboard logins
  remove-user NAME
"""
import argparse
import datetime
import getpass
import ipaddress
import os
import socket
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sg_common as sg  # noqa: E402


def local_ip():
    """The address this computer uses to reach the network (no traffic is sent)."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(('192.0.2.1', 9))
        return s.getsockname()[0]
    except OSError:
        return '127.0.0.1'
    finally:
        s.close()


def make_cert(ip):
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.x509.oid import NameOID
    certs = os.path.join(sg.ROOT, 'certs')
    os.makedirs(certs, exist_ok=True)
    key = ec.generate_private_key(ec.SECP256R1())
    host = socket.gethostname()
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, 'Study Guard (%s)' % host)])
    now = datetime.datetime.now(datetime.timezone.utc)
    san = [x509.DNSName(host), x509.DNSName(host.lower()), x509.DNSName('localhost'),
           x509.IPAddress(ipaddress.ip_address(ip)), x509.IPAddress(ipaddress.ip_address('127.0.0.1'))]
    cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key())
            .serial_number(x509.random_serial_number()).not_valid_before(now - datetime.timedelta(minutes=5))
            .not_valid_after(now + datetime.timedelta(days=1095))
            .add_extension(x509.SubjectAlternativeName(san), critical=False)
            .add_extension(x509.BasicConstraints(ca=False, path_length=None), critical=True)
            .add_extension(x509.ExtendedKeyUsage([x509.oid.ExtendedKeyUsageOID.SERVER_AUTH]), critical=False)
            .sign(key, hashes.SHA256()))
    with open(os.path.join(certs, 'server.key'), 'wb') as f:
        f.write(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    with open(os.path.join(certs, 'server.crt'), 'wb') as f:
        f.write(cert.public_bytes(serialization.Encoding.PEM))
    fp = cert.fingerprint(hashes.SHA256()).hex().upper()
    print('certificate written to', certs)
    print('names: %s, localhost, %s, 127.0.0.1' % (host, ip))
    print('SHA-256 fingerprint:', ':'.join(fp[i:i + 2] for i in range(0, len(fp), 2)))


def set_password(name, display, pw_env=None):
    from werkzeug.security import generate_password_hash
    if pw_env:      # used by Setup-StudyLaptop.ps1, which already asked for the password twice
        pw1 = os.environ.get(pw_env, '')
        pw2 = pw1
    else:
        pw1 = getpass.getpass('New dashboard password for %s: ' % name)
        pw2 = getpass.getpass('Type it again: ')
    if pw1 != pw2:
        sys.exit('The two entries differ. Nothing changed.')
    if len(pw1) < 10:
        sys.exit('Please use at least 10 characters. Nothing changed.')
    con = sg.init_control()
    con.execute('INSERT INTO users(name,pw_hash,display) VALUES(?,?,?) ON CONFLICT(name) DO UPDATE SET pw_hash=excluded.pw_hash, display=COALESCE(excluded.display, users.display)',
                (name, generate_password_hash(pw1), display or name))
    con.commit()
    print('saved dashboard login:', name)


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest='cmd', required=True)
    c = sub.add_parser('make-cert'); c.add_argument('--ip', default=None, help='the laptop\'s address on the home network (default: detected)')
    p = sub.add_parser('set-password'); p.add_argument('name'); p.add_argument('--display'); p.add_argument('--password-env', help='read the password from this environment variable instead of asking')
    sub.add_parser('list-users')
    r = sub.add_parser('remove-user'); r.add_argument('name')
    a = ap.parse_args()
    if a.cmd == 'make-cert':
        make_cert(a.ip or local_ip())
    elif a.cmd == 'set-password':
        set_password(a.name.strip().lower(), a.display, a.password_env)
    elif a.cmd == 'list-users':
        for r_ in sg.init_control().execute('SELECT name, display FROM users'):
            print(r_['name'], '-', r_['display'])
    elif a.cmd == 'remove-user':
        con = sg.init_control()
        con.execute('DELETE FROM users WHERE name=?', (a.name.strip().lower(),))
        con.commit()
        print('removed', a.name)


if __name__ == '__main__':
    main()
