"""Render a coturn config from explicit operator-owned configuration."""
import ipaddress,os,re
from pathlib import Path
ip=os.environ.get('TURN_PUBLIC_IP','').strip()
realm=os.environ.get('TURN_REALM','').strip()
secret=os.environ.get('TURN_SHARED_SECRET','')
address=ipaddress.ip_address(ip)
if not address.is_global:raise SystemExit('TURN_PUBLIC_IP must be a public address.')
if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9.-]{0,252}',realm):raise SystemExit('Set TURN_REALM to your chosen realm.')
if len(secret)<32 or not re.fullmatch(r'[A-Za-z0-9_+=/-]+',secret):raise SystemExit('Set a random TURN_SHARED_SECRET of at least 32 characters.')
lines=['listening-port=3478','tls-listening-port=5349',f'external-ip={ip}',f'realm={realm}',
       'fingerprint','use-auth-secret',f'static-auth-secret={secret}',
       'min-port=49160','max-port=49260','total-quota=100','user-quota=12',
       'stale-nonce=600','no-cli','no-multicast-peers',
       'denied-peer-ip=0.0.0.0-0.255.255.255','denied-peer-ip=10.0.0.0-10.255.255.255',
       'denied-peer-ip=127.0.0.0-127.255.255.255','denied-peer-ip=169.254.0.0-169.254.255.255',
       'denied-peer-ip=172.16.0.0-172.31.255.255','denied-peer-ip=192.168.0.0-192.168.255.255',
       'denied-peer-ip=100.64.0.0-100.127.255.255','denied-peer-ip=::1','denied-peer-ip=fc00::-fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff',
       'log-file=stdout','simple-log']
cert=os.environ.get('TURN_CERTIFICATE','');key=os.environ.get('TURN_PRIVATE_KEY','')
if bool(cert)!=bool(key):raise SystemExit('Set both TLS certificate and private key paths.')
if cert:
    if any('\n' in v or '\r' in v for v in [cert,key]):raise SystemExit('Invalid certificate path.')
    lines += [f'cert={cert}',f'pkey={key}','no-tlsv1','no-tlsv1_1']
else:lines += ['no-tls','no-dtls']
target=Path(__file__).resolve().parent/'turnserver.conf'
target.write_text('\n'.join(lines)+'\n');target.chmod(0o600)
print('Generated turnserver.conf')
