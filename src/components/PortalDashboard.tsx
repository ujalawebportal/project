import { useEffect, useMemo, useState } from 'react';
import { Bell, BellRing, BookOpenCheck, ChevronDown, Paperclip, Users } from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { fetchPortalNotifications } from '@/lib/absenteeAlerts';
import { ensureMyFamilyLinks } from '@/lib/portalAccounts';
import { fetchMyPortalStudents, type PortalStudent, type PortalView } from '@/lib/portalData';
import { PortalProfilePanel } from '@/components/PortalProfilePanel';
import { PortalAttendancePanel } from '@/components/PortalAttendancePanel';
import { PortalFeePanel } from '@/components/PortalFeePanel';
import { PortalHomeworkPanel } from '@/components/PortalHomeworkPanel';
import { PortalLiveClassesPanel } from '@/components/PortalLiveClassesPanel';
import { ParentGalleryPanel } from '@/components/ParentGalleryPanel';
import { PortalExamsPanel } from '@/components/PortalExamsPanel';
import { PortalUtilityPanel } from '@/components/PortalUtilityPanel';
import { StudentPortalCertificates } from '@/components/StudentPortalCertificates';
import { HolidayTomorrowBanner } from '@/components/HolidayTomorrowBanner';
import { PortalBroadcastBanner } from '@/components/PortalBroadcastBanner';
import { PersonAvatar } from '@/components/PersonAvatar';
import { PrincipalsDeskCard } from '@/components/PrincipalsDeskCard';
import { ParentMessageComposer } from '@/components/ParentInboxPanels';
import { PortalQuickActions } from '@/components/PortalQuickActions';
import { SchoolBooklistPanel } from '@/components/SchoolBooklistPanel';
import { PortalPtmPanel } from '@/components/PortalPtmPanel';
import { PortalBehaviorPanel } from '@/components/PortalBehaviorPanel';
import { WallOfFame } from '@/components/WallOfFame';
import type { PortalNotification } from '@/lib/schoolTypes';

// One portal serves both a child who signs in with their admission number and a guardian who
// signs in for the whole family. Both are attached to student records the same way — through
// parent_student_links, which the database fills in automatically for every brother and sister
// that shares a father's CNIC or phone number. So the only difference between the two accounts
// is how many children come back.
//
// This screen owns the child list and the switcher; the eight sections of the portal are
// separate panels, so only one of them is ever on screen at a time. The child record itself
// arrives without the admission number, date of birth, B-Form or CNIC numbers and without the
// submitted documents, so none of those can reach this screen even by accident.
export function PortalDashboard({ onToast, view }: { onToast: (message: string) => void; view: PortalView }) {
  const { profile } = useAuth();
  const [children, setChildren] = useState<PortalStudent[]>([]);
  const [notifications, setNotifications] = useState<PortalNotification[]>([]);
  const [noticeError, setNoticeError] = useState<string | null>(null);
  const [rosterError, setRosterError] = useState<string | null>(null);
  const [activeId, setActiveId] = useState('');
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    if (!profile) return;
    let active = true;

    void (async () => {
      // The family links are refreshed on every visit, so a brother or sister admitted this
      // morning is already in the list by the time the portal opens.
      await ensureMyFamilyLinks();

      const roster = await fetchMyPortalStudents();
      if (!active) return;
      if (roster.error) { setRosterError(roster.error); setLoading(false); return; }
      if (roster.students.length === 0) { setLoading(false); return; }

      setChildren(roster.students);
      setActiveId((current) => (current && roster.students.some((child) => child.id === current)
        ? current
        : roster.students[0]?.id ?? ''));

      const studentIds = roster.students.map((child) => child.id);
      const notices = await fetchPortalNotifications(studentIds);
      if (!active) return;
      setNotifications(notices.notifications);
      setNoticeError(notices.error);
      setLoading(false);
    })();

    return () => { active = false; };
  }, [profile]);

  const childIds = useMemo(() => children.map((child) => child.id), [children]);
  const childNames = useMemo(
    () => Object.fromEntries(children.map((child) => [child.id, child.full_name])),
    [children],
  );
  const student = children.find((child) => child.id === activeId) ?? children[0] ?? null;
  const many = children.length > 1;

  // A school-wide notice (a holiday announcement) carries no child, so it is shown as coming
  // from the school rather than being attributed to one of the children.
  const childName = (studentId: string | null) => {
    if (!studentId) return 'School announcement';
    return childNames[studentId] ?? 'your child';
  };

  if (loading) return <div className="page"><p className="empty-state large">Loading your records…</p></div>;

  if (!student) {
    return (
      <div className="page parent-page">
        <HolidayTomorrowBanner />
        <div className="module-heading">
          <div>
            <span className="eyebrow">Family portal</span>
            <h1>Welcome, {profile?.full_name}</h1>
            <p>Your records will appear here once the school links them to your account.</p>
          </div>
        </div>
        {rosterError && <p className="dmc-warning">{rosterError}</p>}
        <div className="panel" style={{ padding: '45px', textAlign: 'center' }}>
          <Users size={40} style={{ color: '#a2b2bc', margin: '0 auto 14px' }} />
          <p className="empty-state">No student is linked to your account yet. Please contact the school office to be linked.</p>
        </div>
      </div>
    );
  }

  const switcher = many ? (
    <section className="panel portal-switcher">
      <div className="portal-switcher-copy">
        <span className="eyebrow">Brothers and sisters</span>
        <h2>Which child are you viewing?</h2>
        <p>This account is linked to {children.length} students. Choose one and every section of the portal follows them.</p>
      </div>
      <label className="portal-switcher-picker">
        <span>Showing</span>
        <div className="portal-switcher-select">
          <select value={student.id} onChange={(event) => setActiveId(event.target.value)}>
            {children.map((child) => (
              <option key={child.id} value={child.id}>
                {child.full_name} — {child.class_name} · {child.section_name}
              </option>
            ))}
          </select>
          <ChevronDown size={16} />
        </div>
      </label>
    </section>
  ) : null;

  const heading = (
    <div className="module-heading portal-welcome-heading">
      <div className="portal-welcome-info">
        <PersonAvatar photoUrl={student.photo_url} name={student.full_name} className="portal-welcome-avatar" />
        <div>
          <span className="eyebrow">{many ? 'Family portal' : 'Student portal'}</span>
          <h1>{many ? `Welcome, ${profile?.full_name}` : `Welcome, ${student.full_name}`}</h1>
          <p>{student.class_name} · Section {student.section_name}{many ? ` · Viewing ${student.full_name}` : ''}</p>
        </div>
      </div>
      <button className="secondary-button" onClick={() => onToast('Ask the school office to correct any detail that looks wrong.')}>
        Request a correction
      </button>
    </div>
  );

  const content = () => {
    switch (view) {
      case 'attendance':
        return <PortalAttendancePanel studentId={student.id} studentName={student.full_name} />;

      case 'fees':
        return <PortalFeePanel student={student} studentName={student.full_name} />;

      case 'homework':
        return <PortalHomeworkPanel className={student.class_name} sectionName={student.section_name} />;

      case 'liveclasses':
        return (
          <PortalLiveClassesPanel
            onToast={onToast}
            className={student.class_name}
            sectionName={student.section_name}
          />
        );

      case 'gallery':
        return (
          <ParentGalleryPanel
            studentIds={[student.id]}
            studentNames={{ [student.id]: student.full_name }}
            title="Photos & videos for this class"
          />
        );

      case 'exams':
        return (
          <PortalExamsPanel
            studentId={student.id}
            studentName={student.full_name}
            className={student.class_name}
          />
        );

      case 'utility':
        return <PortalUtilityPanel className={student.class_name} sectionName={student.section_name} />;

      case 'booklist':
        return <SchoolBooklistPanel onToast={onToast} portalClassName={student.class_name} />;

      case 'ptm':
        return <PortalPtmPanel studentId={student.id} className={student.class_name} onToast={onToast} />;

      case 'behavior':
        return <PortalBehaviorPanel studentId={student.id} studentName={student.full_name} />;

      default:
        return (
          <div className="portal-stack">
            <PortalProfilePanel student={student} />

            <section className="panel parent-notices-panel">
              <div className="panel-header">
                <div>
                  <span className="eyebrow">Attendance, homework and fee notifications</span>
                  <h2>Notices from the school</h2>
                  <p className="panel-subtitle">
                    {many
                      ? 'A notice appears here as soon as the school records one of your children as absent, on leave or late, publishes new homework, or issues a fee challan.'
                      : 'A notice appears here as soon as the school records you as absent, on leave or late, publishes new homework, or issues a fee challan.'}
                  </p>
                </div>
                <Bell size={20} />
              </div>
              {noticeError && <p className="dmc-warning">{noticeError}</p>}
              {notifications.length === 0 ? (
                <p className="empty-state">No notices yet. When the school records an absence, leave or late arrival, publishes homework, or issues a fee challan, the details will appear here.</p>
              ) : (
                <ul className="parent-notice-list">
                  {notifications.map((notice) => (
                    <li className="parent-notice" key={notice.id}>
                      <span className="parent-notice-icon">{notice.notification_type === 'homework' ? <BookOpenCheck size={15} /> : notice.notification_type === 'homework_reminder' ? <BellRing size={15} /> : <Bell size={15} />}</span>
                      <div>
                        <div className="parent-notice-top">
                          <strong>{notice.title}</strong>
                          <small>{new Date(notice.created_at).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' })}</small>
                        </div>
                        {many && <span className="parent-notice-child">{childName(notice.student_id)}</span>}
                        <p>{notice.body}</p>
                        {notice.attachment_url && (
                          <a className="parent-notice-attachment" href={notice.attachment_url} target="_blank" rel="noreferrer">
                            <Paperclip size={13} /> View the document attached to this notice
                          </a>
                        )}
                      </div>
                    </li>
                  ))}
                </ul>
              )}
            </section>

            <StudentPortalCertificates studentIds={childIds} studentNames={childNames} onToast={onToast} />

            <ParentMessageComposer studentId={student.id} senderName={profile?.full_name ?? ''} onToast={onToast} />
          </div>
        );
    }
  };

  return (
    <div className="page parent-page">
      <HolidayTomorrowBanner />
      {heading}
      {view === 'dashboard' && <PortalQuickActions studentId={student.id} studentName={student.full_name} onToast={onToast} />}
      {view === 'dashboard' && <WallOfFame />}
      {switcher}
      {rosterError && <p className="dmc-warning">{rosterError}</p>}
      {view === 'dashboard' && <PortalBroadcastBanner />}
      {view === 'dashboard' && <PrincipalsDeskCard variant="student" />}
      {content()}
    </div>
  );
}
