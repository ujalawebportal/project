import { supabase } from '@/lib/supabase';

// The activity trail. Every create, edit, approval, decline, fee collection and print is
// written here in the background, with the name and post of the person who did it — read
// from their own profile by the database, never from the browser. Nothing in the app waits
// for a log entry: a failure to record is swallowed so a print or a fee collection is never
// held up or broken by it.
//
// The entries are readable only by an administrator; the table has no write policy at all,
// so the only way a row gets in is through this function.

export type AuditCategory = 'records' | 'fees' | 'approvals' | 'accounts' | 'printing' | 'system';

export type AuditDetails = Record<string, string | number | boolean | null | undefined>;

export async function logAuditEvent(input: {
  action: string;
  category: AuditCategory;
  entityType?: string | null;
  entityId?: string | null;
  entityLabel?: string | null;
  details?: AuditDetails;
  studentId?: string | null;
}): Promise<void> {
  try {
    await supabase.rpc('log_audit_event', {
      p_action: input.action,
      p_category: input.category,
      p_entity_type: input.entityType ?? null,
      p_entity_id: input.entityId ?? null,
      p_entity_label: input.entityLabel ?? null,
      p_details: input.details ?? {},
      p_student_id: input.studentId ?? null,
    });
  } catch {
    // The activity trail is a record, not a gate: an unreachable server must not stop
    // the work the person was doing.
  }
}

// Fire and forget. Callers that cannot await — an onClick handler, a print button — use
// this so the action runs immediately and the entry is written alongside it.
export function logAuditEventInBackground(input: Parameters<typeof logAuditEvent>[0]): void {
  void logAuditEvent(input);
}

export type AuditEntry = {
  id: string;
  actor_id: string | null;
  actor_name: string;
  actor_role: string;
  action: string;
  category: string;
  entity_type: string | null;
  entity_id: string | null;
  entity_label: string | null;
  student_id: string | null;
  details: Record<string, unknown>;
  created_at: string;
};

export type AuditPerson = { id: string | null; name: string };

export type AuditLogResult = {
  entries: AuditEntry[];
  people: AuditPerson[];
  roles: string[];
  categories: string[];
  total: number;
  error: string | null;
};

const EMPTY: AuditLogResult = { entries: [], people: [], roles: [], categories: [], total: 0, error: null };

export async function fetchAuditLogs(filters: {
  actorId?: string | null;
  role?: string | null;
  category?: string | null;
  from?: string | null;
  to?: string | null;
  search?: string | null;
  limit?: number;
} = {}): Promise<AuditLogResult> {
  try {
    const { data, error } = await supabase.rpc('fetch_audit_logs', {
      p_actor_id: filters.actorId ?? null,
      p_role: filters.role ?? null,
      p_category: filters.category ?? null,
      p_from: filters.from || null,
      p_to: filters.to || null,
      p_search: filters.search ?? null,
      p_limit: filters.limit ?? 300,
    });
    if (error) return { ...EMPTY, error: 'The activity log could not be loaded.' };
    const payload = (data ?? {}) as Partial<AuditLogResult> & { error?: string };
    if (payload.error === 'not_admin') return { ...EMPTY, error: 'Only an administrator can read the activity log.' };
    return {
      entries: Array.isArray(payload.entries) ? payload.entries : [],
      people: Array.isArray(payload.people) ? payload.people : [],
      roles: Array.isArray(payload.roles) ? payload.roles : [],
      categories: Array.isArray(payload.categories) ? payload.categories : [],
      total: Number(payload.total ?? 0),
      error: null,
    };
  } catch {
    return { ...EMPTY, error: 'The activity log could not be loaded. Check your connection and try again.' };
  }
}

export type SchoolBackup = {
  generatedAt: string;
  generatedBy: string;
  tableCount: number;
  tables: Record<string, Record<string, unknown>[]>;
  error: string | null;
};

export async function fetchSchoolBackup(): Promise<SchoolBackup> {
  const empty: SchoolBackup = { generatedAt: '', generatedBy: '', tableCount: 0, tables: {}, error: null };
  try {
    const { data, error } = await supabase.rpc('backup_school_data');
    if (error) return { ...empty, error: 'The backup could not be prepared.' };
    const payload = (data ?? {}) as { error?: string; generated_at?: string; generated_by?: string; table_count?: number; tables?: Record<string, Record<string, unknown>[]> };
    if (payload.error === 'not_admin') return { ...empty, error: 'Only an administrator can download a backup.' };
    const tables = payload.tables && typeof payload.tables === 'object' ? payload.tables : {};
    return {
      generatedAt: payload.generated_at ?? '',
      generatedBy: payload.generated_by ?? '',
      tableCount: Number(payload.table_count ?? Object.keys(tables).length),
      tables,
      error: null,
    };
  } catch {
    return { ...empty, error: 'The backup could not be prepared. Check your connection and try again.' };
  }
}

// A backup is written as a file the office can keep. The name carries the day so a folder
// of them sorts itself.
export function downloadTextFile(filename: string, contents: string, mime: string): void {
  const blob = new Blob([contents], { type: mime });
  const url = URL.createObjectURL(blob);
  const anchor = document.createElement('a');
  anchor.href = url;
  anchor.download = filename;
  document.body.appendChild(anchor);
  anchor.click();
  anchor.remove();
  URL.revokeObjectURL(url);
}

export function backupFilename(extension: string): string {
  return `schooldesk-backup-${new Date().toISOString().slice(0, 10)}.${extension}`;
}

const csvCell = (value: unknown): string => {
  if (value === null || value === undefined) return '';
  const text = typeof value === 'object' ? JSON.stringify(value) : String(value);
  return /[",\n\r]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
};

// The activity trail as a spreadsheet: one row per action, with the columns the office
// reads — when, who, what post, what they did, and which record it touched.
export function auditLogsToCsv(entries: AuditEntry[]): string {
  const headers = ['When', 'User', 'Role', 'Category', 'Action', 'Record', 'Record type', 'Details'];
  const rows = entries.map((entry) => [
    new Date(entry.created_at).toLocaleString(),
    entry.actor_name,
    entry.actor_role,
    entry.category,
    entry.action,
    entry.entity_label ?? '',
    entry.entity_type ?? '',
    entry.details && Object.keys(entry.details).length ? JSON.stringify(entry.details) : '',
  ]);
  return [headers, ...rows].map((row) => row.map(csvCell).join(',')).join('\r\n');
}

// The whole database as one spreadsheet per table is not practical in a single file, so the
// spreadsheet export lists every table and how many records it holds. The JSON export is the
// one that carries the data itself.
export function backupSummaryToCsv(backup: SchoolBackup): string {
  const headers = ['Table', 'Records'];
  const rows = Object.entries(backup.tables)
    .map(([table, rowsInTable]) => [table, Array.isArray(rowsInTable) ? rowsInTable.length : 0] as (string | number)[])
    .sort((a, b) => String(a[0]).localeCompare(String(b[0])));
  const meta = [
    ['Prepared at', new Date().toLocaleString()],
    ['Prepared by', backup.generatedBy],
    ['Tables', backup.tableCount],
    [],
  ];
  return [...meta, headers, ...rows].map((row) => row.map(csvCell).join(',')).join('\r\n');
}

// A printable copy of the activity trail, so a page can be filed with the school records.
export function auditLogsToPrintableHtml(entries: AuditEntry[], heading: string): string {
  const escape = (value: unknown) =>
    String(value ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  const rows = entries
    .map((entry) => `<tr>
      <td>${escape(new Date(entry.created_at).toLocaleString())}</td>
      <td>${escape(entry.actor_name)}</td>
      <td>${escape(entry.actor_role)}</td>
      <td>${escape(entry.action)}</td>
      <td>${escape(entry.entity_label ?? '')}</td>
    </tr>`)
    .join('');
  return `<!doctype html><html><head><meta charset="utf-8" /><title>${escape(heading)}</title>
    <style>
      body { font-family: system-ui, sans-serif; padding: 24px; color: #0f172a; }
      h1 { font-size: 20px; margin: 0 0 4px; }
      p { color: #475569; font-size: 12px; margin: 0 0 16px; }
      table { width: 100%; border-collapse: collapse; font-size: 12px; }
      th, td { border: 1px solid #cbd5e1; padding: 6px 8px; text-align: left; vertical-align: top; }
      th { background: #f1f5f9; }
    </style></head><body>
    <h1>${escape(heading)}</h1>
    <p>${entries.length} entries · printed ${escape(new Date().toLocaleString())}</p>
    <table><thead><tr><th>When</th><th>User</th><th>Role</th><th>Action</th><th>Record</th></tr></thead>
    <tbody>${rows}</tbody></table>
    </body></html>`;
}

// A short, readable description of what an entry was about, used on the log table.
export function auditActionLabel(action: string): string {
  return action.replace(/_/g, ' ').replace(/^\w/, (letter) => letter.toUpperCase());
}
