import { useEffect, useRef, useState } from 'react';
import { DatabaseBackup, Download, RefreshCw, Upload, AlertTriangle, FileJson, CheckCircle } from 'lucide-react';
import { fetchBackupStats, exportFullBackup, importFullBackup, type BackupMeta, type FullBackup } from '@/lib/systemSetup';

export function SystemBackupTab({ onToast }: { onToast: (message: string) => void }) {
  const [stats, setStats] = useState<BackupMeta[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [exporting, setExporting] = useState(false);
  const [importing, setImporting] = useState(false);
  const [restoreConfirm, setRestoreConfirm] = useState(false);
  const [pendingBackup, setPendingBackup] = useState<FullBackup | null>(null);
  const [pendingFileName, setPendingFileName] = useState('');
  const fileInputRef = useRef<HTMLInputElement>(null);

  const load = async () => {
    setLoading(true);
    const result = await fetchBackupStats();
    setStats(result.stats);
    setError(result.error ?? '');
    setLoading(false);
  };

  useEffect(() => { void load(); }, []);

  const total = stats.reduce((sum, s) => sum + s.count, 0);

  const downloadSummary = () => {
    const payload = { generatedAt: new Date().toISOString(), tables: stats };
    const blob = new Blob([JSON.stringify(payload, null, 2)], { type: 'application/json' });
    const url = URL.createObjectURL(blob);
    const anchor = document.createElement('a');
    anchor.href = url;
    anchor.download = 'schooldesk-backup-summary.json';
    anchor.click();
    URL.revokeObjectURL(url);
  };

  const downloadFullBackup = async () => {
    setExporting(true);
    onToast('Exporting full database — this may take a moment…');
    try {
      const { backup, error: exportError } = await exportFullBackup();
      if (exportError) {
        onToast(`Backup completed with warnings: ${exportError}`);
      } else {
        onToast(`Full backup ready — ${backup.totalRows} rows from ${backup.tableCount} tables.`);
      }
      const blob = new Blob([JSON.stringify(backup, null, 2)], { type: 'application/json' });
      const url = URL.createObjectURL(blob);
      const anchor = document.createElement('a');
      anchor.href = url;
      const stamp = new Date().toISOString().slice(0, 10);
      anchor.download = `schooldesk-full-backup-${stamp}.json`;
      anchor.click();
      URL.revokeObjectURL(url);
    } catch (err) {
      onToast(`Backup failed: ${String(err)}`);
    } finally {
      setExporting(false);
    }
  };

  const handleFileSelect = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    const reader = new FileReader();
    reader.onload = (ev) => {
      try {
        const parsed = JSON.parse(ev.target?.result as string) as FullBackup;
        if (!parsed || !parsed.tables || typeof parsed.tables !== 'object') {
          onToast('This does not look like a valid SchoolDesk backup file.');
          return;
        }
        setPendingBackup(parsed);
        setPendingFileName(file.name);
        setRestoreConfirm(true);
      } catch {
        onToast('Could not read the backup file — it may be corrupted.');
      }
    };
    reader.readAsText(file);
    e.target.value = '';
  };

  const confirmRestore = async () => {
    if (!pendingBackup) return;
    setRestoreConfirm(false);
    setImporting(true);
    onToast('Restoring data — please do not close this page…');
    try {
      const result = await importFullBackup(pendingBackup);
      if (result.errors.length > 0) {
        onToast(`Restore finished with ${result.errors.length} error(s). ${result.totalRows} rows restored from ${result.tableCount} tables.`);
      } else {
        onToast(`Restore complete — ${result.totalRows} rows from ${result.tableCount} tables. Reloading…`);
      }
      setTimeout(() => window.location.reload(), 1500);
    } catch (err) {
      onToast(`Restore failed: ${String(err)}`);
      setImporting(false);
    }
  };

  if (loading) return <p className="fee-empty">Loading backup summary…</p>;

  return (
    <div className="fee-card">
      <div className="fee-card-head">
        <div>
          <span className="eyebrow">Backup</span>
          <h2>Data Backup Summary</h2>
        </div>
        <button className="secondary-button" onClick={() => void load()}><RefreshCw size={15} /> Refresh</button>
      </div>

      {error && <div className="fee-alert"><span>{error}</span></div>}

      <div className="util-backup-intro">
        <DatabaseBackup size={16} />
        <p>
          This shows how much data each part of the system currently holds. Use "Download Full Backup"
          to export every record into a JSON file you can safely store. Use "Restore from Backup" to
          load that file back if you ever need to recover data.
        </p>
      </div>

      <div className="fee-kpi-grid" style={{ marginBottom: 20 }}>
        <div className="fee-kpi sky">
          <span className="fee-kpi-icon"><DatabaseBackup size={20} /></span>
          <div><span>Total records</span><strong>{total}</strong></div>
        </div>
        <div className="fee-kpi mint">
          <span className="fee-kpi-icon"><DatabaseBackup size={20} /></span>
          <div><span>Tables tracked</span><strong>{stats.length}</strong></div>
        </div>
      </div>

      <div className="table-wrap">
        <table>
          <thead>
            <tr><th>Data Area</th><th className="text-right">Record Count</th></tr>
          </thead>
          <tbody>
            {stats.map((stat) => (
              <tr key={stat.tableName}>
                <td><strong>{stat.tableName}</strong></td>
                <td className="text-right fee-mono">{stat.count}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      <div className="util-form-actions" style={{ justifyContent: 'flex-start', flexWrap: 'wrap', gap: 12 }}>
        <button className="secondary-button" onClick={downloadSummary}><Download size={15} /> Download Summary</button>
        <button
          className="primary-button"
          onClick={() => void downloadFullBackup()}
          disabled={exporting || importing}
        >
          {exporting ? <RefreshCw size={15} className="animate-spin" /> : <FileJson size={15} />}
          {exporting ? ' Exporting…' : ' Download Full Backup (.json)'}
        </button>
        <button
          className="secondary-button"
          onClick={() => fileInputRef.current?.click()}
          disabled={exporting || importing}
        >
          <Upload size={15} /> Restore from Backup (.json)
        </button>
        <input
          ref={fileInputRef}
          type="file"
          accept="application/json,.json"
          style={{ display: 'none' }}
          onChange={handleFileSelect}
        />
      </div>

      {importing && (
        <div className="fee-alert" style={{ marginTop: 16 }}>
          <RefreshCw size={16} className="animate-spin" />
          <span>Restoring data — please do not close this page…</span>
        </div>
      )}

      {restoreConfirm && pendingBackup && (
        <div className="fee-card" style={{ marginTop: 16, border: '1px solid var(--color-warning, #f59e0b)' }}>
          <div className="fee-card-head">
            <div>
              <span className="eyebrow" style={{ color: 'var(--color-warning, #b45309)' }}>Warning</span>
              <h2>Confirm Restore</h2>
            </div>
          </div>
          <div className="util-backup-intro">
            <AlertTriangle size={16} />
            <p>
              You are about to restore <strong>{pendingBackup.totalRows}</strong> rows across{' '}
              <strong>{pendingBackup.tableCount}</strong> tables from
              <br /><strong>{pendingFileName}</strong>
              <br /><br />
              This will overwrite existing records with the same ID. This action cannot be undone.
              The page will reload automatically after the restore completes.
            </p>
          </div>
          <div className="util-form-actions" style={{ justifyContent: 'flex-start', gap: 12 }}>
            <button
              className="primary-button"
              style={{ background: 'var(--color-warning, #f59e0b)' }}
              onClick={() => void confirmRestore()}
            >
              <CheckCircle size={15} /> Yes, Restore Now
            </button>
            <button
              className="secondary-button"
              onClick={() => { setRestoreConfirm(false); setPendingBackup(null); setPendingFileName(''); }}
            >
              Cancel
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
