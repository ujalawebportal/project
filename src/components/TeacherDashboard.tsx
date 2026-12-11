import { useEffect, useMemo, useState } from 'react';
import { BookOpenCheck, CalendarCheck2, CalendarClock, Check, ClipboardList, GraduationCap, Star, Users, Video } from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { useSchoolData } from '@/lib/schoolData';
import { useClassSections } from '@/lib/classSections';
import { inTeacherScope, useTeacherScope } from '@/lib/teacherScope';
import { fetchHomework, type HomeworkEntry } from '@/lib/homework';
import { fetchLiveClasses, formatClassDate, formatClassTime, statusLabel, type LiveClass } from '@/lib/liveClasses';
import { fetchUpcomingMeetings, fetchMyTasks, toggleTaskStatus, type StaffMeeting, type StaffTask } from '@/lib/staffMeetings';
import { fetchPerformanceBoard, type PerformanceRow } from '@/lib/teacherDiary';
import { HolidayTomorrowBanner } from '@/components/HolidayTomorrowBanner';
import { PortalBroadcastBanner } from '@/components/PortalBroadcastBanner';
import { PrincipalsDeskCard } from '@/components/PrincipalsDeskCard';
import { StickyNotesWidget } from '@/components/StickyNotesWidget';
import { WallOfFame } from '@/components/WallOfFame';
import { formatDay } from '@/lib/fees';

type HomeworkRow = Pick<HomeworkEntry, 'id' | 'class_name' | 'section_name' | 'subject_name' | 'due_date' | 'status'>;

// The teacher's landing screen: what has been set, what is running, and how the classes they
// look after are doing today. Every figure is read from the same live school data the rest of
// the workspace uses, so nothing here can drift from the register or the homework diary.
export function TeacherDashboard({ onNavigate, onToast }: { onNavigate: (view: string) => void; onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const { students, attendance, loading } = useSchoolData();
  const { classes, sectionsFor } = useClassSections();
  // The dashboard is the teacher's own day: their classes, their register, their diary.
  const { scope, isTeacher } = useTeacherScope();
  const [homework, setHomework] = useState<HomeworkRow[]>([]);
  const [liveClasses, setLiveClasses] = useState<LiveClass[]>([]);
  const [upcomingMeetings, setUpcomingMeetings] = useState<StaffMeeting[]>([]);
  const [myTasks, setMyTasks] = useState<StaffTask[]>([]);
  const [supportError, setSupportError] = useState<string | null>(null);
  const [board, setBoard] = useState<PerformanceRow[]>([]);

  useEffect(() => {
    let active = true;
    void (async () => {
      const [diary, live, meetings, tasks, boardRows] = await Promise.all([
        fetchHomework(60), fetchLiveClasses(),
        fetchUpcomingMeetings(), profile ? fetchMyTasks(profile.id) : Promise.resolve({ data: null, error: null }),
        fetchPerformanceBoard(),
      ]);
      if (!active) return;
      setHomework(diary.error ? [] : diary.entries.map(({ id, class_name, section_name, subject_name, due_date, status }) => ({ id, class_name, section_name, subject_name, due_date, status })));
      setLiveClasses(live.error ? [] : live.classes);
      setUpcomingMeetings(meetings.data ?? []);
      setMyTasks(tasks.data ?? []);
      setBoard(boardRows.rows);
      setSupportError(diary.error ?? live.error);
    })();
    return () => { active = false; };
  }, [profile?.id]);

  const myStudents = useMemo(
    () => (isTeacher ? students.filter((student) => inTeacherScope(scope, student.class_name, student.section_name)) : students),
    [students, isTeacher, scope],
  );

  const counts = useMemo(() => {
    const mine = new Set(myStudents.map((student) => student.id));
    const myAttendance = isTeacher ? attendance.filter((item) => mine.has(item.student_id)) : attendance;
    const present = myAttendance.filter((item) => item.status === 'present').length;
    const absent = myAttendance.filter((item) => item.status === 'absent').length;
    const late = myAttendance.filter((item) => item.status === 'late').length;
    const marked = present + absent + late;
    return {
      present,
      absent,
      late,
      marked,
      percent: marked ? Math.round((present / marked) * 100) : 0,
      active: myStudents.filter((student) => student.status === 'active').length,
    };
  }, [attendance, myStudents, isTeacher]);

  // The class groups this teacher can see, taken from the roster itself rather than from an
  // assignment list, so a class appears here the moment it has a student on the roll.
  const classGroups = useMemo(() => {
    const map = new Map<string, number>();
    for (const student of myStudents) {
      if (student.status !== 'active') continue;
      const key = `${student.class_name} · ${student.section_name}`;
      map.set(key, (map.get(key) ?? 0) + 1);
    }
    return [...map.entries()].map(([label, total]) => ({ label, total })).sort((a, b) => a.label.localeCompare(b.label));
  }, [myStudents]);

  const draftCount = homework.filter((entry) => entry.status === 'draft').length;
  const running = liveClasses.filter((entry) => entry.status === 'live').length;
  const pendingApproval = liveClasses.filter((entry) => entry.status === 'pending').length;
  const today = new Date().toISOString().slice(0, 10);
  const todayMeetings = useMemo(
    () => upcomingMeetings.filter((m) => m.meeting_date === today && m.approval_status !== 'pending'),
    [upcomingMeetings, today],
  );

  const go = (view: string) => onNavigate(view);

  const refreshTasks = async () => {
    if (!profile) return;
    const { data } = await fetchMyTasks(profile.id);
    setMyTasks(data ?? []);
  };

  return (
    <div className="page dashboard-page">
      <HolidayTomorrowBanner />
      <PortalBroadcastBanner />
      <PrincipalsDeskCard variant="staff" />
      <div className="module-heading">
        <div>
          <span className="eyebrow">Teacher workspace</span>
          <h1>Good to see you, {profile?.full_name}</h1>
          <p>Your register, homework and live classes for today, all in one place.</p>
        </div>
        <button className="primary-button" onClick={() => go('attendance')}>
          <CalendarCheck2 size={17} /> Open the register
        </button>
      </div>

      <div className="stats-row">
        <button className="stat-card blue" onClick={() => go('attendance')}>
          <div className="stat-icon"><CalendarCheck2 size={20} /></div>
          <div><span>Present today</span><strong>{loading ? '—' : `${counts.percent}%`}</strong><small>{counts.present} students checked in</small></div>
        </button>
        <button className="stat-card coral" onClick={() => go('halfday')}>
          <div className="stat-icon"><Users size={20} /></div>
          <div><span>Absent today</span><strong>{loading ? '—' : counts.absent}</strong><small>See the day's gate passes</small></div>
        </button>
        <button className="stat-card green" onClick={() => go('homework')}>
          <div className="stat-icon"><BookOpenCheck size={20} /></div>
          <div><span>Homework set</span><strong>{homework.length}</strong><small>{draftCount ? `${draftCount} still in draft` : 'All published'}</small></div>
        </button>
        <button className="stat-card yellow" onClick={() => go('liveclasses')}>
          <div className="stat-icon"><Video size={20} /></div>
          <div><span>Live classes</span><strong>{running}</strong><small>{pendingApproval ? `${pendingApproval} awaiting approval` : 'Nothing waiting'}</small></div>
        </button>
      </div>

      {supportError && <p className="dmc-warning">{supportError}</p>}

      {todayMeetings.length > 0 && (
        <div className="staff-meeting-alert-banner" role="alert">
          <CalendarClock size={20} />
          <div>
            <strong>Upcoming Staff Meeting{todayMeetings.length > 1 ? 's' : ''} — today</strong>
            {todayMeetings.map((m) => (
              <small key={m.id}>{m.title} · {m.start_time} · {m.mode === 'online' ? 'Online' : 'In-Person'}</small>
            ))}
          </div>
          <button className="secondary-button" onClick={() => go('staffmeetings')}>Open</button>
        </div>
      )}

      <WallOfFame />

      {board.length > 0 && (
        <section className="panel diary-performance-board">
          <div className="panel-header">
            <div>
              <span className="eyebrow"><Star size={14} /> Public Teacher Performance Board</span>
              <h2>Praise stars, warnings &amp; fines</h2>
              <p className="panel-subtitle">Every teacher&apos;s record from the office&apos;s diary copy audits — read-only, the same for everyone.</p>
            </div>
            <button className="text-button" onClick={() => go('teacherdiary')}>Open the diary <span>→</span></button>
          </div>
          <div className="table-wrap">
            <table>
              <thead><tr><th>Teacher</th><th>Gold Stars</th><th>Praise notes</th><th>Warnings</th><th>Fines applied</th><th>Fine total</th></tr></thead>
              <tbody>
                {board.map((row) => (
                  <tr key={row.staffUserId || row.staffName}>
                    <td>{row.staffName}</td>
                    <td><span className="diary-stars-cell">{'⭐'.repeat(Math.min(row.stars, 5))}{row.stars > 5 ? ` ${row.stars}` : row.stars === 0 ? '—' : ''}</span></td>
                    <td>{row.praises}</td>
                    <td>{row.warnings > 0 ? row.warnings : '—'}</td>
                    <td>{row.fines > 0 ? row.fines : '—'}</td>
                    <td>{row.fineTotal > 0 ? `Rs ${Math.round(row.fineTotal).toLocaleString()}` : '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}

      <div className="overview-grid">
        <section className="panel attendance-panel">
          <div className="panel-header">
            <div>
              <span className="eyebrow">Roster pulse</span>
              <h2>Classes on the roll</h2>
              <p className="panel-subtitle">{counts.active} active students across {classes.length} classes.</p>
            </div>
            <GraduationCap size={20} />
          </div>
          {classGroups.length === 0 ? (
            <p className="empty-state">No students are on the roll yet.</p>
          ) : (
            <div className="parent-child-details">
              {classGroups.slice(0, 8).map((group) => (
                <button type="button" className="portal-child-row" key={group.label} onClick={() => go('sections')}>
                  <span><strong>{group.label}</strong><small>{sectionsFor(group.label.split(' · ')[0]).length} sections set up</small></span>
                  <em>{group.total}</em>
                </button>
              ))}
            </div>
          )}
          <button className="panel-link" onClick={() => go('sections')}>Open your sections <span>→</span></button>
        </section>

        <section className="panel activity-panel">
          <div className="panel-header">
            <div>
              <span className="eyebrow">Live classes</span>
              <h2>Next sessions</h2>
              <p className="panel-subtitle">Classes run after school, once an administrator has approved them.</p>
            </div>
            <button className="text-button" onClick={() => go('liveclasses')}>Open <span>→</span></button>
          </div>
          {liveClasses.length === 0 ? (
            <p className="empty-state">No live classes have been scheduled yet.</p>
          ) : (
            <div className="recent-list">
              {liveClasses.slice(0, 5).map((entry) => (
                <div className="recent-item" key={entry.id}>
                  <div>
                    <strong>{entry.class_name} · {entry.subject_name}</strong>
                    <span>{formatClassDate(entry.class_date)} · {formatClassTime(entry.start_time)}</span>
                  </div>
                  <span className="status-pill">{statusLabel(entry.status)}</span>
                </div>
              ))}
            </div>
          )}
        </section>
      </div>

      <section className="panel">
        <div className="panel-header">
          <div>
            <span className="eyebrow">Homework diary</span>
            <h2>Recently set</h2>
            <p className="panel-subtitle">The most recent work you have published for your classes.</p>
          </div>
          <button className="text-button" onClick={() => go('homework')}>Open the diary <span>→</span></button>
        </div>
        {homework.length === 0 ? (
          <p className="empty-state">Nothing has been set yet. Open the homework diary to add today's work.</p>
        ) : (
          <div className="table-wrap">
            <table>
              <thead><tr><th>Class</th><th>Subject</th><th>Due</th><th>Status</th></tr></thead>
              <tbody>
                {homework.slice(0, 8).map((entry) => (
                  <tr key={entry.id}>
                    <td>{entry.class_name} · {entry.section_name}</td>
                    <td>{entry.subject_name}</td>
                    <td className="muted-cell">{entry.due_date ?? '—'}</td>
                    <td><span className={`status-pill${entry.status === 'draft' ? ' status-suspended' : ''}`}>{entry.status === 'draft' ? 'Draft' : 'Published'}</span></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        <button className="add-student-button" onClick={() => { onToast('Pick a class and today\'s work will be saved to the diary.'); go('homework'); }}>
          <BookOpenCheck size={17} /> Set today's homework
        </button>
      </section>

      {(upcomingMeetings.length > 0 || myTasks.length > 0) && (
        <div className="staff-dashboard-sections">
          <section className="panel">
            <div className="panel-header">
              <div>
                <span className="eyebrow"><CalendarClock size={14} /> Staff meetings</span>
                <h2>Upcoming meetings</h2>
              </div>
              <button className="text-button" onClick={() => go('staffmeetings')}>All meetings <span>→</span></button>
            </div>
            {upcomingMeetings.length === 0 ? (
              <p className="empty-state">No meetings scheduled.</p>
            ) : (
              upcomingMeetings.slice(0, 5).map((m) => (
                <div className="staff-meeting-card" key={m.id}>
                  <strong>{m.title}</strong>
                  <small>{formatDay(m.meeting_date)} at {m.start_time} · {m.mode === 'online' ? 'Online' : 'In-Person'}</small>
                </div>
              ))
            )}
          </section>

          <section className="panel">
            <div className="panel-header">
              <div>
                <span className="eyebrow"><ClipboardList size={14} /> Action items</span>
                <h2>My assigned tasks</h2>
              </div>
            </div>
            {myTasks.length === 0 ? (
              <p className="empty-state">No tasks assigned to you.</p>
            ) : (
              myTasks.slice(0, 8).map((task) => {
                const today = new Date().toISOString().slice(0, 10);
                const overdue = task.status === 'pending' && task.due_date < today;
                return (
                  <div key={task.id} className={`staff-task-dash-row${task.status === 'completed' ? ' done' : ''}`}>
                    <button
                      className="staff-task-dash-check"
                      onClick={() => { void toggleTaskStatus(task.id, task.status).then(() => { void refreshTasks(); }); }}
                      title={task.status === 'completed' ? 'Mark as pending' : 'Mark as completed'}
                    >
                      {task.status === 'completed' && <Check size={12} />}
                    </button>
                    <div className="staff-task-dash-info">
                      <strong>{task.description}{overdue && <span className="overdue-badge">Overdue</span>}</strong>
                      <small>Due {formatDay(task.due_date)}</small>
                    </div>
                  </div>
                );
              })
            )}
          </section>
        </div>
      )}

      <StickyNotesWidget onToast={onToast} />
    </div>
  );
}
