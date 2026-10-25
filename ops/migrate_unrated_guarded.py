"""Guarded migration-only workflow. Not executed by preparation tasks."""
from __future__ import annotations
import hashlib, json, os, subprocess, sys
from datetime import datetime
from pathlib import Path
from urllib.parse import urlparse
import getpass
import psycopg2

ROOT=Path(__file__).resolve().parents[1]
MIGRATION='0020_unrated_customer_rating'
CONFIRM='MIGRATE_ONLY_0020_UNRATED_APPROVED'

def sha(path):
    h=hashlib.sha256(); h.update(Path(path).read_bytes()); return h.hexdigest()
def manifest(path): return json.loads(Path(path).read_text(encoding='utf-8-sig'))
def snapshot(url):
    conn=psycopg2.connect(url); conn.set_session(readonly=True, autocommit=False)
    try:
        with conn.cursor() as c:
            c.execute('SET TRANSACTION READ ONLY')
            values=[]
            for table in ('crm_doctor','crm_pharmacy'):
                c.execute(f'SELECT id,rating FROM {table} ORDER BY id')
                values.extend((table,int(i),r or '') for i,r in c.fetchall())
            raw=json.dumps(values,ensure_ascii=False,separators=(',',':')).encode()
            return {'count':len(values),'sha256':hashlib.sha256(raw).hexdigest()}
    finally: conn.rollback(); conn.close()
def main():
    url=os.environ.get('DATABASE_URL') or getpass.getpass('DATABASE_URL (hidden): ')
    if urlparse(url).scheme.lower() not in {'postgres','postgresql'}: raise SystemExit('Refused: PostgreSQL-only.')
    if os.environ.get('UNRATED_MIGRATION_CONFIRMATION') != CONFIRM: raise SystemExit('Refused: exact confirmation required.')
    archive=Path(os.environ['UNRATED_BACKUP_ARCHIVE']); mf=Path(os.environ['UNRATED_BACKUP_MANIFEST']); m=manifest(mf)
    if m.get('filename') != archive.name or int(m.get('size_bytes',-1)) != archive.stat().st_size or str(m.get('sha256','')).lower()!=sha(archive) or datetime.now().timestamp()-archive.stat().st_mtime>86400: raise SystemExit('Refused: backup manifest/archive mismatch or stale.')
    before=snapshot(url)
    env=os.environ.copy(); env['DATABASE_URL']=url
    subprocess.run([sys.executable,str(ROOT/'backend/manage.py'),'migrate','crm',MIGRATION,'--database','default','--noinput'],cwd=ROOT/'backend',env=env,check=True)
    after=snapshot(url)
    if before != after: raise SystemExit('Refused: existing customer rating snapshot changed.')
    print(json.dumps({'migration':MIGRATION,'existing_customer_snapshot_before':before,'existing_customer_snapshot_after':after,'writes':{'migration_only':True,'customer_rating_updates':False}},ensure_ascii=False))
if __name__=='__main__': main()
