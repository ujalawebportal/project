import { useEffect, useMemo, useState } from 'react';
import { CalendarCheck, Plus, Trash2, Check, X, Printer, Users } from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { useClassSections } from '@/lib/classSections';
import { useSchoolData } from '@/lib/schoolData';
import { inTeacherScope, useTeacherScope } from '@/lib/teacherScope';
import { canManage_ptm, canMark_ptm } from '@/lib/ptmAccess';
import {
  createPtmSession,
  deletePtmSession,
  fetchPtmAttendance,
  fetchPtmSessions,
  updatePtmSessionStatus,
  upsertPtmAttendance,
  type PtmAttendance,
  type PtmSession,
} from '@/lib/ptm';
import type { Student } from '@/lib/schoolTypes';

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

// PTM Scheduling panel — admin and office assistant can schedule, edit status, delete.
export function PtmSchedulePanel({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const { classes } = useClassSections();
  const [sessions, setSessions] = useState<PtmSession[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [showForm, setShowForm] = useState(false);
  const [busy, setBusy] = useState(false);
  const [title, setTitle] = useState('Parent-Teacher Meeting');
  const [date, setDate] = useState(new Date().toISOString().slice(0, 10));
  const [startTime, setStartTime] = useState('09:00');
  const [endTime, setEndTime] = useState('12:00');
  const [selectedClasses, setSelectedClasses] = useState<string[]>([]);
  const [note, setNote] = useState('');

  const canSchedule = canManage_ptm(profile?.role);

  const load = async () => {
    setLoading(true);
    const { sessions: list, error: err } = await fetchPtmSessions();
    setSessions(list);
    setError(err);
    setLoading(false);
  };

  useEffect(() => { void load(); }, []);

  const toggleClass = (cls: string) => {
    setSelectedClasses((prev) => prev.includes(cls) ? prev.filter((c) => c !== cls) : [...prev, cls]);
  };

  const handleCreate = async () => {
    if (!title.trim() || !date) { onToast('Title and date are required.'); return; }
    setBusy(true);
    const { error } = await createPtmSession({
      title: title.trim(),
      ptm_date: date,
      start_time: startTime,
      end_time: endTime,
      target_classes: selectedClasses.length > 0 ? selectedClasses : null,
      note: note.trim(),
      created_by: profile?.id ?? null,
      created_by_name: profile?.full_name ?? null,
    });
    setBusy(false);
    if (error) { onToast(error); return; }
    onToast('PTM scheduled.');
    setShowForm(false);
    setTitle('Parent-Teacher Meeting');
    setDate(new Date().toISOString().slice(0, 10));
    setStartTime('09:00');
    setEndTime('12:00');
    setSelectedClasses([]);
    setNote('');
    void load();
  };

  const handleStatusChange = async (id: string, status: 'scheduled' | 'completed' | 'cancelled') => {
    const { error } = await updatePtmSessionStatus(id, status);
    if (error) { onToast(error); return; }
    onToast('PTM status updated.');
    void load();
  };

  const handleDelete = async (id: string) => {
    setBusy(true);
    const { error } = await deletePtmSession(id);
    setBusy(false);
    if (error) { onToast(error); return; }
    onToast('PTM removed.');
    void load();
  };

  if (loading) return <section className="panel"><p className="empty-state">Loading PTM schedule…</p></section>;

  return (
    <section className="panel" style={{ marginBottom: '20px' }}>
      <div className="panel-header">
        <div>
          <span className="eyebrow">Parent-Teacher Meetings</span>
          <h2>PTM Schedule</h2>
          <p className="panel-subtitle">
            {canSchedule ? 'Schedule a meeting, then mark attendance after it takes place.' : 'Upcoming and past parent-teacher meetings.'}
          </p>
        </div>
        <CalendarCheck size={20} />
      </div>
      {error && <p className="dmc-warning">{error}</p>}
      <div style={{ padding: '0 20px 20px' }}>
        {canSchedule && !showForm && (
          <button type="button" className="primary-button" style={{ marginBottom: '14px' }} onClick={() => setShowForm(true)}>
            <Plus size={16} /> Schedule a PTM
          </button>
        )}

        {showForm && (
          <div style={{ border: '1px solid var(--border-color)', borderRadius: '12px', padding: '16px', marginBottom: '14px' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '12px' }}>
              <strong>Schedule a new PTM</strong>
              <button type="button" className="icon-button" onClick={() => setShowForm(false)}><X size={16} /></button>
            </div>
            <div style={{ display: 'flex', gap: '12px', flexWrap: 'wrap' }}>
              <label className="form-field" style={{ flex: '1 1 200px' }}>
                <span className="form-label">Title</span>
                <input type="text" value={title} onChange={(e) => setTitle(e.target.value)} maxLength={200} />
              </label>
              <label className="form-field" style={{ flex: '1 1 120px' }}>
                <span className="form-label">Date</span>
                <input type="date" value={date} onChange={(e) => setDate(e.target.value)} />
              </label>
              <label className="form-field" style={{ flex: '1 1 100px' }}>
                <span className="form-label">Start time</span>
                <input type="time" value={startTime} onChange={(e) => setStartTime(e.target.value)} />
              </label>
              <label className="form-field" style={{ flex: '1 1 100px' }}>
                <span className="form-label">End time</span>
                <input type="time" value={endTime} onChange={(e) => setEndTime(e.target.value)} />
              </label>
            </div>
            <label className="form-field" style={{ marginTop: '12px' }}>
              <span className="form-label">Note (optional)</span>
              <input type="text" value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. First term progress discussion" maxLength={500} />
            </label>
            <div style={{ marginTop: '12px' }}>
              <span className="form-label">Target classes (leave empty for all)</span>
              <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap', marginTop: '6px' }}>
                {classes.map((cls) => (
                  <button
                    key={cls}
                    type="button"
                    className={selectedClasses.includes(cls) ? 'primary-button' : 'secondary-button'}
                    style={{ padding: '5px 10px', fontSize: '0.75rem' }}
                    onClick={() => toggleClass(cls)}
                  >
                    {cls}
                  </button>
                ))}
              </div>
            </div>
            <div style={{ marginTop: '14px' }}>
              <button type="button" className="primary-button" disabled={busy} onClick={() => void handleCreate()}>
                Schedule PTM
              </button>
            </div>
          </div>
        )}

        {sessions.length === 0 ? (
          <p className="empty-state">No PTM has been scheduled yet.{canSchedule ? ' Click "Schedule a PTM" to begin.' : ''}</p>
        ) : (
          <div className="recent-list">
            {sessions.map((session) => (
              <div key={session.id} className="recent-item" style={{ flexDirection: 'column', alignItems: 'stretch', gap: '8px' }}>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start' }}>
                  <div>
                    <strong>{session.title}</strong>
                    <span>{new Date(session.ptm_date).toLocaleDateString(undefined, { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric' })} · {session.start_time || '—'} to {session.end_time || '—'}</span>
                  </div>
                  <span className={`status-pill${session.status === 'completed' ? '' : session.status === 'cancelled' ? ' status-suspended' : ' status-suspended'}`}>
                    {session.status === 'scheduled' ? 'Scheduled' : session.status === 'completed' ? 'Completed' : 'Cancelled'}
                  </span>
                </div>
                {session.target_classes && session.target_classes.length > 0 && (
                  <small style={{ color: 'var(--text-muted)' }}>Classes: {session.target_classes.join(', ')}</small>
                )}
                {session.note && <p style={{ margin: 0, fontSize: '0.875rem', color: 'var(--text-muted)' }}>{session.note}</p>}
                <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
                  {canSchedule && (
                    <>
                      <select
                        value={session.status}
                        onChange={(e) => void handleStatusChange(session.id, e.target.value as 'scheduled' | 'completed' | 'cancelled')}
                        style={{ fontSize: '0.8125rem', padding: '4px 8px' }}
                      >
                        <option value="scheduled">Scheduled</option>
                        <option value="completed">Completed</option>
                        <option value="cancelled">Cancelled</option>
                      </select>
                      <button type="button" className="secondary-button" style={{ padding: '5px 10px', fontSize: '0.8125rem' }} disabled={busy} onClick={() => void handleDelete(session.id)}>
                        <Trash2 size={13} /> Remove
                      </button>
                    </>
                  )}
                </div>
              </div>
            ))}
          </div>
        )}
      </div>
    </section>
  );
}

// PTM Attendance panel — admin and teachers can mark attendance and remarks per student.
export function PtmAttendancePanel({
  session,
  students,
  onToast,
}: {
  session: PtmSession;
  students: Student[];
  onToast: (message: string) => void;
}) {
  const { profile } = useAuth();
  const { scope, isTeacher } = useTeacherScope();
  const [attendance, setAttendance] = useState<PtmAttendance[]>([]);
  const [loading, setLoading] = useState(true);
  const [edits, setEdits] = useState<Record<string, { status: 'attended' | 'absent'; remarks: string }>>({});
  const [savingId, setSavingId] = useState<string | null>(null);
  const canMark = canMark_ptm(profile?.role);

  useEffect(() => {
    void (async () => {
      const { items, error } = await fetchPtmAttendance(session.id);
      if (error) { onToast(error); setLoading(false); return; }
      setAttendance(items);
      setLoading(false);
    })();
  }, [session.id]);

  // Filter students by target_classes if set, and by teacher scope if teacher
  const eligibleStudents = useMemo(() => {
    let list = students.filter((s) => s.status === 'active');
    if (session.target_classes && session.target_classes.length > 0) {
      list = list.filter((s) => session.target_classes!.includes(s.class_name));
    }
    if (isTeacher) {
      list = list.filter((s) => inTeacherScope(scope, s.class_name, s.section_name));
    }
    return list.sort((a, b) => a.full_name.localeCompare(b.full_name));
  }, [students, session.target_classes, isTeacher, scope]);

  const attMap = useMemo(() => {
    const m = new Map<string, PtmAttendance>();
    for (const a of attendance) m.set(a.student_id, a);
    return m;
  }, [attendance]);

  const getEdit = (studentId: string) => {
    if (edits[studentId]) return edits[studentId];
    const existing = attMap.get(studentId);
    return { status: existing?.attendance_status ?? 'absent', remarks: existing?.remarks ?? '' };
  };

  const setEdit = (studentId: string, field: 'status' | 'remarks', value: string) => {
    setEdits((prev) => ({
      ...prev,
      [studentId]: { ...getEdit(studentId), ...prev[studentId], [field]: value },
    }));
  };

  const handleSave = async (studentId: string) => {
    const edit = getEdit(studentId);
    setSavingId(studentId);
    const { error } = await upsertPtmAttendance({
      ptm_session_id: session.id,
      student_id: studentId,
      attendance_status: edit.status,
      remarks: edit.remarks.trim() || null,
      marked_by: profile?.id ?? null,
      marked_by_name: profile?.full_name ?? null,
    });
    setSavingId(null);
    if (error) { onToast(error); return; }
    onToast('Attendance saved.');
    setEdits((prev) => { const next = { ...prev }; delete next[studentId]; return next; });
    // Reload
    const { items } = await fetchPtmAttendance(session.id);
    if (items) setAttendance(items);
  };

  if (loading) return <p className="empty-state">Loading attendance…</p>;

  return (
    <div>
      {eligibleStudents.length === 0 ? (
        <p className="empty-state">No students are eligible for this PTM.</p>
      ) : (
        <div className="table-wrap">
          <table>
            <thead><tr><th>Student</th><th>Class</th><th>Section</th><th style={{ width: '120px' }}>Attendance</th><th>Remarks</th>{canMark && <th></th>}</tr></thead>
            <tbody>
              {eligibleStudents.map((student) => {
                const edit = getEdit(student.id);
                return (
                  <tr key={student.id}>
                    <td>{student.full_name}</td>
                    <td>{student.class_name}</td>
                    <td>{student.section_name}</td>
                    <td>
                      <select
                        value={edit.status}
                        onChange={(e) => setEdit(student.id, 'status', e.target.value)}
                        disabled={!canMark}
                        style={{ fontSize: '0.8125rem' }}
                      >
                        <option value="absent">Absent</option>
                        <option value="attended">Attended</option>
                      </select>
                    </td>
                    <td>
                      <input
                        type="text"
                        value={edit.remarks}
                        onChange={(e) => setEdit(student.id, 'remarks', e.target.value)}
                        placeholder="Brief feedback…"
                        maxLength={500}
                        disabled={!canMark}
                        style={{ width: '100%' }}
                      />
                    </td>
                    {canMark && (
                      <td>
                        <button type="button" className="secondary-button" style={{ padding: '5px 8px', fontSize: '0.75rem' }} disabled={savingId === student.id} onClick={() => void handleSave(student.id)}>
                          <Check size={12} /> {savingId === student.id ? '…' : 'Save'}
                        </button>
                      </td>
                    )}
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}

// Full PTM management module — combines schedule list + attendance marking + printable summary.
// Admin/Office Assistant see the schedule with management controls.
// Teachers see the schedule and can mark attendance for their classes.
export function PtmModule({
  students,
  onToast,
}: {
  students: Student[];
  onToast: (message: string) => void;
}) {
  const { profile } = useAuth();
  const [sessions, setSessions] = useState<PtmSession[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [selectedSession, setSelectedSession] = useState<PtmSession | null>(null);
  const [showSummary, setShowSummary] = useState<PtmSession | null>(null);

  const load = async () => {
    setLoading(true);
    const { sessions: list, error: err } = await fetchPtmSessions();
    setSessions(list);
    setError(err);
    setLoading(false);
  };

  useEffect(() => { void load(); }, []);

  const canSchedule = canManage_ptm(profile?.role);

  if (loading) return <section className="panel"><p className="empty-state">Loading PTM…</p></section>;
  if (error) return <section className="panel"><p className="dmc-warning">{error}</p></section>;

  // If a session is selected, show attendance marking for that session
  if (selectedSession) {
    return (
      <section className="panel" style={{ marginBottom: '20px' }}>
        <div className="panel-header">
          <div>
            <span className="eyebrow">{selectedSession.title}</span>
            <h2>PTM Attendance & Remarks</h2>
            <p className="panel-subtitle">{new Date(selectedSession.ptm_date).toLocaleDateString()} · {selectedSession.start_time || '—'} to {selectedSession.end_time || '—'}</p>
          </div>
          <button className="text-button" onClick={() => setSelectedSession(null)}>Back to list <span>→</span></button>
        </div>
        <div style={{ padding: '0 20px 20px' }}>
          <PtmAttendancePanel session={selectedSession} students={students} onToast={onToast} />
        </div>
      </section>
    );
  }

  // If showing the printable summary
  if (showSummary) {
    return <PtmSummaryPrint session={showSummary} students={students} onToast={onToast} onClose={() => setShowSummary(null)} />;
  }

  // Otherwise show the schedule list
  return (
    <div>
      <PtmSchedulePanel onToast={onToast} />
      {sessions.length > 0 && (
        <section className="panel" style={{ marginBottom: '20px' }}>
          <div className="panel-header">
            <div>
              <span className="eyebrow">Mark attendance</span>
              <h2>Record PTM attendance</h2>
              <p className="panel-subtitle">Pick a session to mark which parents attended and add feedback remarks.</p>
            </div>
            <Users size={20} />
          </div>
          <div style={{ padding: '0 20px 20px' }}>
            <div className="recent-list">
              {sessions.filter((s) => s.status !== 'cancelled').map((session) => (
                <div key={session.id} className="recent-item" style={{ justifyContent: 'space-between' }}>
                  <div>
                    <strong>{session.title}</strong>
                    <span>{new Date(session.ptm_date).toLocaleDateString()} · {session.start_time || '—'}</span>
                  </div>
                  <div style={{ display: 'flex', gap: '8px' }}>
                    <button type="button" className="secondary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem' }} onClick={() => setSelectedSession(session)}>
                      Mark attendance
                    </button>
                    <button type="button" className="secondary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem' }} onClick={() => setShowSummary(session)}>
                      <Printer size={13} /> Summary
                    </button>
                  </div>
                </div>
              ))}
            </div>
          </div>
        </section>
      )}
    </div>
  );
}

// Printable PTM Attendance Summary — fetches attendance for a session and renders a print-friendly sheet.
function PtmSummaryPrint({
  session,
  students,
  onToast,
  onClose,
}: {
  session: PtmSession;
  students: Student[];
  onToast: (message: string) => void;
  onClose: () => void;
}) {
  const [attendance, setAttendance] = useState<PtmAttendance[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    void (async () => {
      const { items, error } = await fetchPtmAttendance(session.id);
      if (error) { onToast(error); setLoading(false); return; }
      setAttendance(items);
      setLoading(false);
    })();
  }, [session.id]);

  const attMap = new Map<string, PtmAttendance>();
  for (const a of attendance) attMap.set(a.student_id, a);

  const eligible = students.filter((s) => {
    if (s.status !== 'active') return false;
    if (session.target_classes && session.target_classes.length > 0) return session.target_classes.includes(s.class_name);
    return true;
  }).sort((a, b) => a.class_name.localeCompare(b.class_name) || a.full_name.localeCompare(b.full_name));

  const attended = eligible.filter((s) => attMap.get(s.id)?.attendance_status === 'attended').length;
  const absent = eligible.length - attended;

  return (
    <section className="panel" style={{ marginBottom: '20px' }}>
      <div className="panel-header">
        <div>
          <span className="eyebrow">Printable summary</span>
          <h2>PTM Attendance Summary</h2>
          <p className="panel-subtitle">{session.title} — {new Date(session.ptm_date).toLocaleDateString()}</p>
        </div>
        <div style={{ display: 'flex', gap: '8px' }}>
          <button type="button" className="secondary-button" onClick={() => window.print()}><Printer size={15} /> Print</button>
          <button type="button" className="secondary-button" onClick={onClose}>Close</button>
        </div>
      </div>
      <div style={{ padding: '0 20px 20px' }}>
        {loading ? (
          <p className="empty-state">Loading summary…</p>
        ) : (
          <>
            <div style={{ display: 'flex', gap: '20px', marginBottom: '16px' }}>
              <div><strong>{eligible.length}</strong> students invited</div>
              <div><strong>{attended}</strong> attended</div>
              <div><strong>{absent}</strong> absent</div>
              <div><strong>{eligible.length ? Math.round((attended / eligible.length) * 100) : 0}%</strong> attendance</div>
            </div>
            <div className="table-wrap">
              <table>
                <thead><tr><th>#</th><th>Student</th><th>Class</th><th>Section</th><th>Attendance</th><th>Remarks</th><th>Marked by</th></tr></thead>
                <tbody>
                  {eligible.map((student, i) => {
                    const att = attMap.get(student.id);
                    return (
                      <tr key={student.id}>
                        <td className="muted-cell">{i + 1}</td>
                        <td>{student.full_name}</td>
                        <td>{student.class_name}</td>
                        <td>{student.section_name}</td>
                        <td>
                          <span className={`status-pill${att?.attendance_status === 'attended' ? '' : ' status-suspended'}`}>
                            {att?.attendance_status === 'attended' ? 'Attended' : 'Absent'}
                          </span>
                        </td>
                        <td className="muted-cell">{att?.remarks || '—'}</td>
                        <td className="muted-cell">{att?.marked_by_name || '—'}</td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </>
        )}
      </div>
    </section>
  );
}
