const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');

test('the backup account can only read, and has no password in the repository',()=>{
  const sql=fs.readFileSync('supabase/migrations/20261201090000_backup_reader.sql','utf8');
  assert.ok(sql.includes('create role onomo_backup login bypassrls connection limit 2;'));
  assert.ok(sql.includes('grant pg_read_all_data to onomo_backup;'));
  assert.ok(!/pg_write_all_data|grant\s+(insert|update|delete|all)/i.test(sql),'no write right');
  assert.ok(sql.includes("alter role onomo_backup set default_transaction_read_only = on;"));
  assert.ok(!/password\s+'[^<]/i.test(sql),'the password is set by the administrator, not stored here');
});

test('the PC script checks the copy, keeps 7 copies at least, and never stores the password in clear',()=>{
  const script=fs.readFileSync('ops/pc-backup/Backup-Onomo.ps1','utf8');
  const install=fs.readFileSync('ops/pc-backup/Install-OnomoBackup.ps1','utf8');
  assert.ok(script.includes('--format custom'));
  assert.ok(script.includes('& $pgRestore --list $tempFile'),'the copy is read back before it reaches the NAS');
  assert.ok(script.includes('Select-Object -Skip 7'),'the 7 most recent copies are always kept');
  assert.ok(script.includes("Remove-Item Env:PGPASSWORD"));
  assert.ok(install.includes("-AsSecureString")&&install.includes('ConvertFrom-SecureString'),'DPAPI, typed by the administrator');
  assert.ok(install.includes('-StartWhenAvailable'),'a run missed while the PC was off starts at the next start-up');
  for(const text of [script,install])assert.equal(text.charCodeAt(0),0xFEFF,'UTF-8 with BOM for Windows PowerShell 5.1');
});
