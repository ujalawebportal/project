import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  Download, FileJson, FileSpreadsheet, Filter, Loader as Loader2, Printer, RefreshCw, ScrollText, ShieldCheck, X,
} from 'lucide-react';
import {
  auditLogsToCsv,
  auditLogsToPrintableHtml,
  auditActionLabel,
  backupFilename,
  backupSummaryToCsv,
  downloadTextFile,
  fetchAuditLogs,
  fetchSchoolBackup,
  logAuditEventInBackground,
  type AuditEntry,
  type AuditLogResult,
} from '@/lib/auditLog';

const ROLE_LABELS: Record<string, string> = {
  admin: 'Admin',
  teacher: 'Teacher',
  parent: 'Parent',
  office_assistant: 'Office Assistant',
  accountant: 'Accountant',
  support_staff: 'Support Staff',
  student: 'Student',
  student_parent: 'Student / Parent',
  unknown: 'Unknown',
};

const CATEGORY_LABELS: Record<string, string> = {
  records: 'Student records',
  fees: 'Fees',
  approvals: 'Approvals',
  accounts: 'Accounts',
  printing: 'Printing',
  system: 'System',
};

const roleLabel = (role: string) => ROLE_LABELS[role] ?? role;
const categoryLabel = (category: string) => CATEGORY_LABELS[category] ?? category;

const EMPTY_RESULT: AuditLogResult = { entries: [], people: [], roles: [], categories: [], total: 0, error: null };

const formatStamp = (value: string) => {
  const parsed = new Date(value);
  return Number.isNaN(parsed.getTime()) ? value : parsed.toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
};

// What an entry was about, in the space of one line. The values are read back as text so a
// nested detail never prints as a wall of JSON on the table.
const detailSummary = (details: Record<string, unknown>): string => {
  const parts = Object.entries(details ?? {})
    .filter(([, value]) => value !== null && value !== undefined && value !== '')
    .map(([key, value]) => `${key.replace(/_/g, ' ')}: ${typeof value === 'object' ? JSON.stringify(value) : String(value)}`);
  return parts.join(' · ');
};

export function AuditLogBackupPanel({ onToast }: { onToast: (message: string) => void }) {
  const [result, setResult] = useState<AuditLogResult>(EMPTY_RESULT);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<string | null>(null);

  const [actorId, setActorId] = useState('');
  const [role, setRole] = useState('');
  const [category, setCategory] = useState('');
  const [from, setFrom] = useState('');
  const [to, setTo] = useState('');
  const [search, setSearch] = useState('');

  const [backupBusy, setBackupBusy] = useState<'json' | 'csv' | null>(null);
  const [backupNote, setBackupNote] = useState<string | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    const data = await fetchAuditLogs({ actorId, role, category, from, to, search, limit: 500 });
    setResult(data);
    setLoadError(data.error);
    setLoading(false);
  }, [actorId, role, category, from, to, search]);

  useEffect(() => { void load(); }, [load]);

  const filtersActive = Boolean(actorId || role || category || from || to || search);
  const clearFilters = () => { setActorId(''); setRole(''); setCategory(''); setFrom(''); setTo(''); setSearch(''); };

  const people = useMemo(() => {
    const seen = new Map<string, string>();
    for (const person of result.people) {
      if (person.id && !seen.has(person.id)) seen.set(person.id, person.name || 'Unknown user');
    }
    return Array.from(seen, ([id, name]) => ({ id, name })).sort((a, b) => a.name.localeCompare(b.name));
  }, [result.people]);

  const roles = useMemo(() => Array.from(new Set(result.roles.filter(Boolean))).sort(), [result.roles]);
  const categories = useMemo(() => Array.from(new Set(result.categories.filter(Boolean))).sort(), [result.categories]);

  const runBackup = async (format: 'json' | 'csv') => {
    setBackupBusy(format);
    try {
      const backup = await fetchSchoolBackup();
      if (backup.error) { onToast(backup.error); return; }
      if (format === 'json') {
        downloadTextFile(backupFilename('json'), JSON.stringify({
          generated_at: backup.generatedAt,
          generated_by: backup.generatedBy,
          table_count: backup.tableCount,
          tables: backup.tables,
        }), 'application/json');
      } else {
        downloadTextFile(backupFilename('csv'), backupSummaryToCsv(backup), 'text/csv;charset=utf-8;');
      }
      setBackupNote(`Last backup taken ${new Date().toLocaleString()} · ${backup.tableCount} tables · by ${backup.generatedBy || 'administrator'}`);
      logAuditEventInBackground({
        action: format === 'json' ? 'backup_downloaded_json' : 'backup_downloaded_csv',
        category: 'system',
        entityType: 'backup',
        entityLabel: `${backup.tableCount} tables`,
        details: { format, tables: backup.tableCount },
      });
      onToast(format === 'json' ? 'Full backup downloaded as a JSON file.' : 'Backup summary downloaded as a CSV file.');
    } finally {
      setBackupBusy(null);
    }
  };

  const exportLogCsv = () => {
    if (result.entries.length === 0) { onToast('There is nothing to export for these filters.'); return; }
    downloadTextFile(`schooldesk-activity-${new Date().toISOString().slice(0, 10)}.csv`, auditLogsToCsv(result.entries), 'text/csv;charset=utf-8;');
    logAuditEventInBackground({ action: 'activity_log_exported', category: 'printing', entityType: 'audit_log', entityLabel: `${result.entries.length} entries`, details: { format: 'csv', filters: filtersActive ? 'applied' : 'none' } });
    onToast('The activity log was exported as a spreadsheet.');
  };

  // Printing runs through a hidden frame so the log does not have to replace the screen the
  // administrator is working on.
  const printLog = () => {
    if (result.entries.length === 0) { onToast('There is nothing to print for these filters.'); return; }
    const html = auditLogsToPrintableHtml(result.entries, 'SchoolDesk activity log');
    const frame = document.createElement('iframe');
    frame.setAttribute('aria-hidden', 'true');
    frame.style.position = 'fixed';
    frame.style.right = '0';
    frame.style.bottom = '0';
    frame.style.width = '0';
    frame.style.height = '0';
    frame.style.border = '0';
    document.body.appendChild(frame);
    const doc = frame.contentDocument;
    if (!doc) { frame.remove(); onToast('The print view could not be opened.'); return; }
    doc.open();
    doc.write(html);
    doc.close();
    window.setTimeout(() => {
      frame.contentWindow?.focus();
      frame.contentWindow?.print();
      window.setTimeout(() => frame.remove(), 1500);
    }, 300);
    logAuditEventInBackground({ action: 'activity_log_printed', category: 'printing', entityType: 'audit_log', entityLabel: `${result.entries.length} entries`, details: { filters: filtersActive ? 'applied' : 'none' } });
  };

  return (
    <div className="admin-panel audit-panel">
      <div className="admin-header">
        <div>
          <span className="eyebrow"><ShieldCheck size={13} /> Administrator only</span>
          <h2>Activity logs &amp; backup</h2>
          <p>Every admission, edit, approval, decline, fee collection and print is recorded here with the name and post of the person who did it. Nothing on this screen is visible to any other role, and the log cannot be edited or deleted from the app.</p>
        </div>
        <div className="admin-header-actions">
          <button className="secondary-button" onClick={() => void load()} disabled={loading}>
            {loading ? <Loader2 size={16} className="spin" /> : <RefreshCw size={16} />} Refresh
          </button>
          <button className="secondary-button" onClick={exportLogCsv} disabled={loading}>
            <FileSpreadsheet size={16} /> Export log (CSV)
          </button>
          <button className="secondary-button" onClick={printLog} disabled={loading}>
            <Printer size={16} /> Print log
          </button>
        </div>
      </div>

      <div className="audit-stats">
        <div className="admin-stat"><ScrollText size={20} /><strong>{result.total}</strong><span>Entries recorded</span></div>
        <div className="admin-stat"><Filter size={20} /><strong>{result.entries.length}</strong><span>Shown after filters</span></div>
        <div className="admin-stat"><ShieldCheck size={20} /><strong>{people.length}</strong><span>People on record</span></div>
      </div>

      <section className="panel backup-card">
        <div className="backup-card-copy">
          <span className="eyebrow"><Download size={13} /> One-click backup</span>
          <h2>Keep a copy of the whole school</h2>
          <p>Downloads every table the school keeps — students, attendance, fees, certificates, accounts and this activity log — as a single file the office can store safely. Take one before a big change or at the end of each term.</p>
          {backupNote ? <small className="backup-note">{backupNote}</small> : null}
        </div>
        <div className="backup-card-actions">
          <button className="primary-button" onClick={() => void runBackup('json')} disabled={backupBusy !== null}>
            {backupBusy === 'json' ? <Loader2 size={16} className="spin" /> : <FileJson size={16} />} Download full backup (JSON)
          </button>
          <button className="secondary-button" onClick={() => void runBackup('csv')} disabled={backupBusy !== null}>
            {backupBusy === 'csv' ? <Loader2 size={16} className="spin" /> : <FileSpreadsheet size={16} />} Download summary (CSV)
          </button>
        </div>
      </section>

      <section className="panel audit-filters">
        <div className="audit-filter-grid">
          <label className="control-field">
            User
            <select value={actorId} onChange={(event) => setActorId(event.target.value)}>
              <option value="">Everyone</option>
              {people.map((person) => <option key={person.id} value={person.id}>{person.name}</option>)}
            </select>
          </label>
          <label className="control-field">
            Role
            <select value={role} onChange={(event) => setRole(event.target.value)}>
              <option value="">Every role</option>
              {roles.map((item) => <option key={item} value={item}>{roleLabel(item)}</option>)}
            </select>
          </label>
          <label className="control-field">
            Category
            <select value={category} onChange={(event) => setCategory(event.target.value)}>
              <option value="">Every category</option>
              {categories.map((item) => <option key={item} value={item}>{categoryLabel(item)}</option>)}
            </select>
          </label>
          <label className="control-field">
            From
            <input type="date" value={from} onChange={(event) => setFrom(event.target.value)} />
          </label>
          <label className="control-field">
            To
            <input type="date" value={to} onChange={(event) => setTo(event.target.value)} />
          </label>
          <label className="control-field audit-search-field">
            Search
            <input value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Name, action or record" />
          </label>
        </div>
        {filtersActive ? (
          <button className="text-button" onClick={clearFilters}><X size={14} /> Clear filters</button>
        ) : null}
      </section>

      {loadError ? <div className="approval-banner error">{loadError}</div> : null}

      <section className="panel">
        <div className="table-toolbar">
          <div>
            <span className="eyebrow">Activity trail</span>
            <h2 className="audit-table-heading">What happened, and who did it</h2>
          </div>
          <span className="result-count">{result.entries.length} of {result.total} entries</span>
        </div>
        <div className="table-wrap">
          <table>
            <thead>
              <tr><th>When</th><th>User</th><th>Role</th><th>Action</th><th>Record</th><th>Details</th></tr>
            </thead>
            <tbody>
              {result.entries.map((entry: AuditEntry) => (
                <tr key={entry.id}>
                  <td className="muted-cell audit-when">{formatStamp(entry.created_at)}</td>
                  <td><strong>{entry.actor_name}</strong></td>
                  <td><span className={`role-badge role-${entry.actor_role}`}>{roleLabel(entry.actor_role)}</span></td>
                  <td>
                    <span className="audit-action">{auditActionLabel(entry.action)}</span>
                    <small className="audit-category">{categoryLabel(entry.category)}</small>
                  </td>
                  <td>{entry.entity_label ?? '—'}</td>
                  <td className="muted-cell audit-details">{detailSummary(entry.details) || '—'}</td>
                </tr>
              ))}
            </tbody>
          </table>
          {result.entries.length === 0 ? (
            <div className="empty-state large">
              {loading ? 'Loading the activity trail…' : filtersActive ? 'No activity matches these filters.' : 'No activity has been recorded yet. Actions will appear here as the school uses the app.'}
            </div>
          ) : null}
        </div>
      </section>
    </div>
  );
}
