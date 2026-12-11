import { useEffect, useMemo, useState } from 'react';
import { ClipboardList, MessageCircle, Pencil, Plus, Printer, Trash2, X } from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { useSchoolData } from '@/lib/schoolData';
import { useClassSections } from '@/lib/classSections';
import { inTeacherScope, useTeacherScope } from '@/lib/teacherScope';
import { formatDay } from '@/lib/fees';
import { todayKey } from '@/lib/attendance';
import { SchoolLogo } from '@/components/SchoolLogo';
import { SCHOOL_NAME } from '@/lib/noticeText';
import { usePrintSheet } from '@/lib/usePrintSheet';
import { pickWhatsAppContact, whatsappLink, type AlertSendMode } from '@/lib/whatsapp';
import {
  addBehaviorEntry, deleteBehaviorEntry, fetchBehaviorEntries, updateBehaviorEntry,
  BEHAVIOR_CATEGORIES, BEHAVIOR_TYPES,
  type BehaviorEntry, type BehaviorType, type BehaviorCategory,
} from '@/lib/behavior';

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

type EditState = {
  id: string | null;
  student_id: string;
  student_name: string;
  class_name: string;
  section_name: string;
  entry_date: string;
  entry_type: BehaviorType;
  category: BehaviorCategory;
  description: string;
  show_on_portal: boolean;
};

const emptyEdit = (date: string): EditState => ({
  id: null, student_id: '', student_name: '', class_name: '', section_name: '',
  entry_date: date, entry_type: 'minor_warning', category: 'behavior',
  description: '', show_on_portal: true,
});

const TYPE_BADGE: Record<BehaviorType, string> = {
  positive: 'behavior-badge positive',
  minor_warning: 'behavior-badge warning',
  serious_complaint: 'behavior-badge serious',
};

const TYPE_LABEL: Record<BehaviorType, string> = {
  positive: 'Positive',
  minor_warning: 'Minor Warning',
  serious_complaint: 'Serious Complaint',
};

const CATEGORY_LABEL: Record<BehaviorCategory, string> = {
  discipline: 'Discipline',
  uniform: 'Uniform / Cleanliness',
  homework: 'Homework',
  behavior: 'Behavior',
};

export function BehaviorModule({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const { students, loading: studentsLoading } = useSchoolData();
  const { classes } = useClassSections();
  const { scope, isTeacher } = useTeacherScope();

  const [entries, setEntries] = useState<BehaviorEntry[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [editing, setEditing] = useState<EditState | null>(null);
  const [busy, setBusy] = useState(false);
  const [printing, setPrinting] = useState(false);

  // Filters
  const [filterStudent, setFilterStudent] = useState('');
  const [filterClass, setFilterClass] = useState('');
  const [filterType, setFilterType] = useState<string>('');

  const canManage = profile?.role === 'admin' || profile?.role === 'office_assistant' || profile?.role === 'teacher';
  const canSendWhatsapp = profile?.role === 'admin' || profile?.role === 'office_assistant';

  // Teachers see only their scoped students; admins/office assistants see all
  const scopedStudents = useMemo(() => {
    if (!isTeacher) return students;
    return students.filter((s) => inTeacherScope(scope, s.class_name, s.section_name));
  }, [students, isTeacher, scope]);

  const scopedClasses = useMemo(() => {
    if (!isTeacher) return classes;
    const set = new Set<string>();
    for (const s of scopedStudents) { if (s.status === 'active') set.add(s.class_name); }
    return [...set].sort();
  }, [scopedStudents, classes, isTeacher]);

  const load = async () => {
    setLoading(true);
    const { entries: list, error: err } = await fetchBehaviorEntries();
    setEntries(list);
    setError(err);
    setLoading(false);
  };

  useEffect(() => { void load(); }, []);

  // Filter entries by teacher scope, student, class, type
  const filtered = useMemo(() => {
    let list = entries;
    if (isTeacher) {
      list = list.filter((e) => inTeacherScope(scope, e.class_name, e.section_name));
    }
    if (filterStudent) list = list.filter((e) => e.student_id === filterStudent);
    if (filterClass) list = list.filter((e) => e.class_name === filterClass);
    if (filterType) list = list.filter((e) => e.entry_type === filterType);
    return list;
  }, [entries, isTeacher, scope, filterStudent, filterClass, filterType]);

  const handleSave = async () => {
    if (!editing) return;
    if (!editing.student_id) { onToast('Select a student first.'); return; }
    if (!editing.description.trim()) { onToast('Write a description.'); return; }
    setBusy(true);
    if (editing.id) {
      const { error } = await updateBehaviorEntry(editing.id, {
        entry_date: editing.entry_date,
        entry_type: editing.entry_type,
        category: editing.category,
        description: editing.description.trim(),
        show_on_portal: editing.show_on_portal,
      });
      setBusy(false);
      if (error) { onToast(error); return; }
      onToast('Entry updated.');
    } else {
      const { error } = await addBehaviorEntry(
        {
          student_id: editing.student_id,
          student_name: editing.student_name,
          class_name: editing.class_name,
          section_name: editing.section_name,
          entry_date: editing.entry_date,
          entry_type: editing.entry_type,
          category: editing.category,
          description: editing.description.trim(),
          show_on_portal: editing.show_on_portal,
        },
        profile?.id ?? null,
        profile?.full_name ?? null,
      );
      setBusy(false);
      if (error) { onToast(error); return; }
      onToast('Behavior entry recorded.');
    }
    setEditing(null);
    void load();
  };

  const handleDelete = async (id: string) => {
    setBusy(true);
    const { error } = await deleteBehaviorEntry(id);
    setBusy(false);
    if (error) { onToast(error); return; }
    onToast('Entry deleted.');
    void load();
  };

  const handleWhatsapp = (entry: BehaviorEntry) => {
    const student = students.find((s) => s.id === entry.student_id);
    if (!student) { onToast('Student record not found for WhatsApp.'); return; }
    const contact = pickWhatsAppContact(student);
    if (!contact.number) { onToast('No WhatsApp number found for this student.'); return; }
    const message = `Behavior & Complaints notice for ${entry.student_name} on ${formatDay(entry.entry_date)}: ${entry.entry_type.replace(/_/g, ' ')} — ${entry.description}`;
    const link = whatsappLink(contact.number, message, 'wa.me' as AlertSendMode);
    window.open(link, '_blank', 'noopener');
  };

  // Print sheet
  const printContent = useMemo(() => {
    if (filtered.length === 0) return null;
    return (
      <section className="print-only print-dmc-sheet print-behavior-report" aria-hidden="true">
        <div className="print-header">
          <SchoolLogo alt={`${SCHOOL_NAME} logo`} />
          <div className="print-header-copy">
            <h1>{SCHOOL_NAME}</h1>
            <p>Behavior &amp; Complaints Report</p>
          </div>
          <div className="print-header-admitted">
            <span>Generated</span>
            <strong>{formatDay(todayKey())}</strong>
          </div>
        </div>
        <div className="print-fee-section">
          <h2>Summary</h2>
          <p className="dmc-period-note">
            {filterClass ? `Class: ${filterClass}  ·  ` : ''}{filterType ? `Type: ${TYPE_LABEL[filterType as BehaviorType]}  ·  ` : ''}{filtered.length} entr{filtered.length === 1 ? 'y' : 'ies'}
          </p>
          <table className="print-dmc-table">
            <thead>
              <tr><th>Date</th><th>Student</th><th>Class</th><th>Type</th><th>Category</th><th>Description</th></tr>
            </thead>
            <tbody>
              {filtered.map((e) => (
                <tr key={e.id}>
                  <td>{formatDay(e.entry_date)}</td>
                  <td>{e.student_name}</td>
                  <td>{e.class_name} {e.section_name ? `· ${e.section_name}` : ''}</td>
                  <td>{TYPE_LABEL[e.entry_type]}</td>
                  <td>{CATEGORY_LABEL[e.category]}</td>
                  <td>{e.description}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        <div className="print-signatures">
          <div className="print-signature"><span>Prepared by</span></div>
          <div className="print-signature"><span>Class Teacher</span></div>
          <div className="print-signature"><span>Principal</span></div>
        </div>
      </section>
    );
  }, [filtered, filterClass, filterType]);

  const printSheet = usePrintSheet(printing, printContent);

  const print = () => {
    if (filtered.length === 0) { onToast('No entries to print.'); return; }
    setPrinting(true);
    window.setTimeout(() => { window.print(); setPrinting(false); }, 150);
  };

  return (
    <div className="admin-panel behavior-module">
      {printSheet}
      <div className="admin-header">
        <div>
          <span className="eyebrow">Student Welfare</span>
          <h2>Behavior &amp; Complaints</h2>
          <p>Record appreciation, warnings, and complaints. Choose what appears on the parent portal and print a report when needed.</p>
        </div>
      </div>

      {error && <div className="fee-alert"><ClipboardList size={16} /><span>{error}</span></div>}

      <div className="behavior-toolbar">
        <label className="control-field">
          <span>Student</span>
          <select value={filterStudent} onChange={(e) => setFilterStudent(e.target.value)}>
            <option value="">All students</option>
            {scopedStudents.map((s) => <option key={s.id} value={s.id}>{s.full_name} ({s.class_name})</option>)}
          </select>
        </label>
        <label className="control-field">
          <span>Class</span>
          <select value={filterClass} onChange={(e) => setFilterClass(e.target.value)}>
            <option value="">All classes</option>
            {scopedClasses.map((cls) => <option key={cls} value={cls}>{cls}</option>)}
          </select>
        </label>
        <label className="control-field">
          <span>Type</span>
          <select value={filterType} onChange={(e) => setFilterType(e.target.value)}>
            <option value="">All types</option>
            {BEHAVIOR_TYPES.map((t) => <option key={t.value} value={t.value}>{t.label}</option>)}
          </select>
        </label>
        <div className="behavior-toolbar-actions">
          <button className="secondary-button" onClick={print} disabled={filtered.length === 0}>
            <Printer size={15} /> Print Report
          </button>
          {canManage && !editing && (
            <button className="primary-button" onClick={() => setEditing(emptyEdit(todayKey()))}>
              <Plus size={16} /> Add Entry
            </button>
          )}
        </div>
      </div>

      {editing && (
        <div className="behavior-edit-form">
          <div className="behavior-edit-head">
            <strong>{editing.id ? 'Edit entry' : 'New behavior entry'}</strong>
            <button className="close-button" onClick={() => setEditing(null)}><X size={16} /></button>
          </div>
          <div className="behavior-edit-grid">
            <label className="form-field">
              <span className="form-label">Student</span>
              <select
                value={editing.student_id}
                disabled={!!editing.id}
                onChange={(e) => {
                  const s = scopedStudents.find((st) => st.id === e.target.value);
                  if (s) setEditing({ ...editing, student_id: s.id, student_name: s.full_name, class_name: s.class_name, section_name: s.section_name });
                }}
              >
                <option value="">Select student</option>
                {scopedStudents.map((s) => <option key={s.id} value={s.id}>{s.full_name} ({s.class_name} {s.section_name})</option>)}
              </select>
            </label>
            <label className="form-field">
              <span className="form-label">Date</span>
              <input type="date" value={editing.entry_date} onChange={(e) => setEditing({ ...editing, entry_date: e.target.value })} />
            </label>
            <label className="form-field">
              <span className="form-label">Type</span>
              <select value={editing.entry_type} onChange={(e) => setEditing({ ...editing, entry_type: e.target.value as BehaviorType })}>
                {BEHAVIOR_TYPES.map((t) => <option key={t.value} value={t.value}>{t.label}</option>)}
              </select>
            </label>
            <label className="form-field">
              <span className="form-label">Category</span>
              <select value={editing.category} onChange={(e) => setEditing({ ...editing, category: e.target.value as BehaviorCategory })}>
                {BEHAVIOR_CATEGORIES.map((c) => <option key={c.value} value={c.value}>{c.label}</option>)}
              </select>
            </label>
            <label className="form-field behavior-desc-field">
              <span className="form-label">Description</span>
              <textarea rows={3} value={editing.description} onChange={(e) => setEditing({ ...editing, description: e.target.value })} placeholder="Describe the incident or appreciation…" maxLength={1000} />
            </label>
            <label className="behavior-portal-toggle">
              <input type="checkbox" checked={editing.show_on_portal} onChange={(e) => setEditing({ ...editing, show_on_portal: e.target.checked })} />
              <span>Show on Parent Portal</span>
            </label>
          </div>
          <div className="behavior-edit-footer">
            <button className="primary-button" disabled={busy} onClick={() => void handleSave()}>
              {editing.id ? 'Update' : 'Save'} entry
            </button>
          </div>
        </div>
      )}

      {loading ? (
        <p className="empty-state">Loading entries…</p>
      ) : filtered.length === 0 ? (
        <p className="empty-state">No behavior entries yet.{canManage ? ' Click "Add Entry" to record one.' : ''}</p>
      ) : (
        <div className="table-wrap">
          <table>
            <thead>
              <tr>
                <th>Date</th><th>Student</th><th>Class</th><th>Type</th><th>Category</th><th>Description</th>
                {canManage && <th>Portal</th>}
                {canManage && <th></th>}
              </tr>
            </thead>
            <tbody>
              {filtered.map((entry) => (
                <tr key={entry.id}>
                  <td className="muted-cell">{formatDay(entry.entry_date)}</td>
                  <td><strong>{entry.student_name}</strong></td>
                  <td>{entry.class_name}{entry.section_name ? ` · ${entry.section_name}` : ''}</td>
                  <td><span className={TYPE_BADGE[entry.entry_type]}>{TYPE_LABEL[entry.entry_type]}</span></td>
                  <td>{CATEGORY_LABEL[entry.category]}</td>
                  <td className="behavior-desc-cell">{entry.description}</td>
                  {canManage && <td>{entry.show_on_portal ? <span className="sms-status sent">Visible</span> : <span className="sms-status pending">Hidden</span>}</td>}
                  {canManage && (
                    <td style={{ display: 'flex', gap: '6px' }}>
                      {canSendWhatsapp && (
                        <button className="icon-button" title="Send WhatsApp notice" onClick={() => handleWhatsapp(entry)}>
                          <MessageCircle size={14} />
                        </button>
                      )}
                      <button className="icon-button" title="Edit" onClick={() => setEditing({
                        id: entry.id, student_id: entry.student_id, student_name: entry.student_name,
                        class_name: entry.class_name, section_name: entry.section_name,
                        entry_date: entry.entry_date, entry_type: entry.entry_type,
                        category: entry.category, description: entry.description,
                        show_on_portal: entry.show_on_portal,
                      })}>
                        <Pencil size={14} />
                      </button>
                      <button className="icon-button" title="Delete" disabled={busy} onClick={() => void handleDelete(entry.id)}>
                        <Trash2 size={14} />
                      </button>
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}
