import { useEffect, useState } from 'react';
import { CalendarCheck } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { fetchPtmAttendance, fetchPtmSessions, type PtmAttendance, type PtmSession } from '@/lib/ptm';

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

// Portal-side view: parents see upcoming PTM sessions and whether they attended + remarks.
export function PortalPtmPanel({
  studentId,
  className,
  onToast,
}: {
  studentId: string;
  className: string;
  onToast: (message: string) => void;
}) {
  const [sessions, setSessions] = useState<PtmSession[]>([]);
  const [attendance, setAttendance] = useState<PtmAttendance[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    void (async () => {
      const [sessRes, attRes] = await Promise.all([
        fetchPtmSessions(),
        fetchPtmAttendanceByStudent(studentId),
      ]);
      if (sessRes.error || attRes.error) {
        setError(sessRes.error || attRes.error || UNREACHABLE);
        setLoading(false);
        return;
      }
      // Filter sessions relevant to this student's class
      const relevant = sessRes.sessions.filter((s) =>
        s.status !== 'cancelled' && (
          !s.target_classes || s.target_classes.length === 0 || s.target_classes.includes(className)
        ),
      );
      setSessions(relevant);
      setAttendance(attRes.items);
      setLoading(false);
    })();
  }, [studentId, className]);

  if (loading) return <p className="empty-state">Loading PTM information…</p>;
  if (error) return <p className="dmc-warning">{error}</p>;

  const attMap = new Map<string, PtmAttendance>();
  for (const a of attendance) attMap.set(a.ptm_session_id, a);

  if (sessions.length === 0) return <p className="empty-state">No parent-teacher meetings are scheduled.</p>;

  return (
    <section className="panel" style={{ marginBottom: '20px' }}>
      <div className="panel-header">
        <div>
          <span className="eyebrow">Parent-Teacher Meetings</span>
          <h2>PTM Schedule & Feedback</h2>
          <p className="panel-subtitle">Upcoming meetings and feedback from past sessions.</p>
        </div>
        <CalendarCheck size={20} />
      </div>
      <div style={{ padding: '0 20px 20px' }}>
        <div className="recent-list">
          {sessions.map((session) => {
            const att = attMap.get(session.id);
            const isPast = new Date(session.ptm_date) < new Date();
            return (
              <div key={session.id} className="recent-item" style={{ flexDirection: 'column', alignItems: 'stretch', gap: '6px' }}>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start' }}>
                  <div>
                    <strong>{session.title}</strong>
                    <span>{new Date(session.ptm_date).toLocaleDateString(undefined, { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric' })} · {session.start_time || '—'} to {session.end_time || '—'}</span>
                  </div>
                  {isPast && att && (
                    <span className={`status-pill${att.attendance_status === 'attended' ? '' : ' status-suspended'}`}>
                      {att.attendance_status === 'attended' ? 'Attended' : 'Absent'}
                    </span>
                  )}
                  {!isPast && <span className="status-pill">Upcoming</span>}
                </div>
                {session.note && <p style={{ margin: 0, fontSize: '0.875rem', color: 'var(--text-muted)' }}>{session.note}</p>}
                {att?.remarks && (
                  <div style={{ background: 'var(--surface-2)', borderRadius: '8px', padding: '8px 12px' }}>
                    <small style={{ color: 'var(--text-muted)', display: 'block', marginBottom: '4px' }}>Teacher's feedback</small>
                    <p style={{ margin: 0, fontSize: '0.875rem' }}>{att.remarks}</p>
                  </div>
                )}
              </div>
            );
          })}
        </div>
      </div>
    </section>
  );
}

// Helper: fetch all PTM attendance rows for a specific student across all sessions.
async function fetchPtmAttendanceByStudent(studentId: string): Promise<{ items: PtmAttendance[]; error: string | null }> {
  try {
    const { data, error } = await fetchPtmAttendanceForStudent(studentId);
    return { items: data, error };
  } catch {
    return { items: [], error: UNREACHABLE };
  }
}

// Fetches all PTM attendance records for a single student. We query the table directly
// because the RLS policy allows parents to read all rows (they only see their children's
// sessions in the UI anyway).
async function fetchPtmAttendanceForStudent(studentId: string): Promise<{ data: PtmAttendance[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_ptm_attendance')
      .select('id, ptm_session_id, student_id, attendance_status, remarks, marked_by, marked_by_name, updated_at')
      .eq('student_id', studentId);
    if (error) return { data: [], error: UNREACHABLE };
    return { data: (data ?? []) as PtmAttendance[], error: null };
  } catch {
    return { data: [], error: UNREACHABLE };
  }
}
