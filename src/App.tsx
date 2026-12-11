import { Fragment, useEffect, useMemo, useState, type FormEvent, type ReactNode } from 'react';
import { AppearanceCard, type AccentId } from '@/components/AppearanceCard';
import { EspressoDashboard } from '@/components/EspressoDashboard';
import { NotificationBell } from '@/components/NotificationBell';
import { PrivacyEyeButton } from '@/components/AmountPrivacy';
import { CertificateVerificationPage } from '@/components/CertificateVerificationPage';
import { readVerificationRequest } from '@/lib/certificateVerification';
import { SchoolLogo } from '@/components/SchoolLogo';
import { Bell, BookOpenCheck, BookMarked, CalendarCheck, CalendarCheck2, CalendarDays, Check, ChevronDown, ClipboardList, ClipboardCheck, Coffee, Coins, CreditCard, FileBadge2, FileText, GraduationCap, Images, KeyRound, LayoutDashboard, Lock, LogOut, Mail, MapPin, Menu, MessageCircle, MoveHorizontal as MoreHorizontal, PanelLeftClose, PanelLeftOpen, Percent, Plus, ScrollText, Search, Send, Shield, DoorOpen, NotebookPen, Settings, Settings2, ShieldCheck, Moon, Sun, UserPlus, Users, UserRoundX, UsersRound, Video, Wallet, Wrench, X } from 'lucide-react';
import { StudentSearch } from '@/components/StudentSearch';
import { SendStudentNoticeModal } from '@/components/SendStudentNoticeModal';
import { StudentIdCardGenerator } from '@/components/StudentIdCardGenerator';
import { OtherInformation } from '@/components/OtherInformation';
import type { AdmissionFormState, InformationRecord, Student } from '@/lib/schoolTypes';
import { validateFeeFields } from '@/lib/admissionFees';
import { AdmissionForm } from '@/components/AdmissionForm';
import { BlankAdmissionSheet } from '@/components/BlankAdmissionSheet';
import { fetchInstitutionProfile, type InstitutionProfile } from '@/lib/systemSetup';
import type { InformationDraft } from '@/components/InformationRecords';
import { createAdmissionForm, fetchNextAdmissionNumber } from '@/lib/admissionFormState';
import { findSiblingGroups } from '@/lib/feeAdjustments';
import { fetchSiblingDiscountRules, siblingContextFor, type SiblingDiscountRule } from '@/lib/feeDiscountRules';
import { buildFamilyLedger } from '@/lib/familyLedger';
import type { FamilyStatementInfo } from '@/lib/familyStatement';
import { fetchFeeStructures, type FeeStructure } from '@/lib/fees';
import { AuthProvider, useAuth, type UserRole } from '@/lib/auth';
import { canApproveGatePassRole, isCounterRole, isOfficeAssistantRole } from '@/lib/access';
import { designationFor } from '@/lib/staffCertificates';
import { GlossyIcon, type GlossyIconName } from '@/components/GlossyIcon';
import { SchoolDataProvider, useSchoolData, type AddStudentResult, type Attendance } from '@/lib/schoolData';
import { ClassSectionProvider } from '@/lib/classSections';
import { AuthPage } from '@/components/AuthPage';
import { AdminPanel } from '@/components/AdminPanel';
import { StaffManagement } from '@/components/StaffManagement';
import { StaffCheckInCard } from '@/components/StaffCheckInCard';
import { ExaminationModule } from '@/components/ExaminationModule';
import { FinanceModule } from '@/components/FinanceModule';
import { UtilityToolsModule } from '@/components/UtilityToolsModule';
import { IssueStudentCertificateModule } from '@/components/IssueStudentCertificateModule';
import { SystemSetupModule } from '@/components/SystemSetupModule';
import { NoticeTemplateSettings } from '@/components/NoticeTemplateSettings';
import { SchoolLetterheadCard } from '@/components/SchoolLetterheadCard';
import type { NoticeContext } from '@/lib/sentNotices';
import { LockScreen } from '@/components/LockScreen';
import { ReadOnlyGuard } from '@/components/ReadOnlyGuard';
import { ProfileAvatar, ProfilePhotoPicker } from '@/components/ProfilePhoto';
import { SectionManager } from '@/components/SectionManager';
import { AttendanceManager } from '@/components/AttendanceManager';
import { AbsenteeAlertsPanel } from '@/components/AbsenteeAlertsPanel';
import { PromoteStudentsPanel } from '@/components/PromoteStudentsPanel';
import { WithdrawStudentsPanel } from '@/components/WithdrawStudentsPanel';
import { FeeManagementPanel } from '@/components/FeeManagementPanel';
import { NeonClock } from '@/components/NeonClock';
import { SchoolAssistant, type PaperCheckRequest } from '@/components/SchoolAssistant';
import { fetchAbsenteeQueue } from '@/lib/absenteeAlerts';
import { fetchPendingGalleryCount } from '@/lib/galleryMedia';
import { fetchQueuedHomeworkAlertCount } from '@/lib/homeworkAlerts';
import { todayKey } from '@/lib/attendance';
import { fetchStaffAttendanceSummary, type StaffAttendanceSummary } from '@/lib/staffQrAttendance';
import { PortalDashboard, TeacherDashboard } from '@/components/RoleDashboards';
import { StickyNotesWidget } from '@/components/StickyNotesWidget';
import { BehaviorModule } from '@/components/BehaviorModule';
import { StaffMeetingModule } from '@/components/StaffMeetingModule';
import { TeacherDiaryModule } from '@/components/TeacherDiaryModule';
import { asPortalView } from '@/lib/portalData';
import { HomeworkModule } from '@/components/HomeworkModule';
import { HalfDayGatePass } from '@/components/HalfDayGatePass';
import { CredentialsModal } from '@/components/CredentialsModal';
import { ChangePasswordModal } from '@/components/ChangePasswordModal';
import { SessionProvider } from '@/lib/sessionContext';
import { SessionSwitcher } from '@/components/SessionSwitcher';
import { AdmissionWelcomeModal } from '@/components/AdmissionWelcomeModal';
import { WelcomeBanner } from '@/components/WelcomeBanner';
import { WallOfFame } from '@/components/WallOfFame';
import { QuestionPaperModule } from '@/components/QuestionPaperModule';
import { ContentProtectionGuard, isContentProtectedRole } from '@/components/ContentProtectionGuard';
import { HolidayTomorrowBanner } from '@/components/HolidayTomorrowBanner';
import { MobilePortalShell, useIsMobile } from '@/components/MobilePortalShell';

import { LiveClassesModule } from '@/components/LiveClassesModule';
import { GalleryModule } from '@/components/GalleryModule';
import { FeeRecoveryAuditPanel } from '@/components/FeeRecoveryAuditPanel';
import { ApprovalCenter } from '@/components/ApprovalCenter';
import { AuditLogBackupPanel } from '@/components/AuditLogBackupPanel';
import { fetchPendingApprovalCounts, type PendingApprovalCounts } from '@/lib/pendingApprovals';
import { StudentReportsTab } from '@/components/StudentReportsTab';
import { AdminBroadcastComposer } from '@/components/AdminBroadcastComposer';
import { PrincipalMessageEditor } from '@/components/PrincipalMessageEditor';
import { AdminParentInbox, ParentMessageComposer } from '@/components/ParentInboxPanels';
import { TeacherSyllabusPanel, AdminSyllabusOverview } from '@/components/SyllabusTrackerPanels';
import { TermSyllabusReadOnly } from '@/components/TermSyllabusTab';
import { SchoolBooklistPanel } from '@/components/SchoolBooklistPanel';
import { PtmModule } from '@/components/PtmModule';
import { PortalPtmPanel } from '@/components/PortalPtmPanel';
import { PortalBroadcastBanner } from '@/components/PortalBroadcastBanner';
import { BirthdayNavButton, BirthdayWishesModal, useBirthdayWishes } from '@/components/BirthdayWishes';
import {
  ensureParentLogin,
  generatePassword,
  provisionPortalAccount,
  usernameFromAdmissionNumber,
  type PortalCredentials,
} from '@/lib/portalAccounts';
import {
  guardianNameFor,
  parentUsernameFor,
  pickAdmissionContact,
  prepareAdmissionWelcome,
  type AdmissionWelcome,
} from '@/lib/admissionWelcome';

export type View = 'dashboard' | 'students' | 'admission' | 'sections' | 'attendance' | 'sms' | 'promotions' | 'fees' | 'homework' | 'liveclasses' | 'halfday' | 'staff' | 'exams' | 'finance' | 'utility' | 'setup' | 'withdrawals' | 'certificates' | 'other' | 'reports' | 'settings' | 'users' | 'myattendance' | 'gallery' | 'approvals' | 'audit' | 'parentinbox' | 'syllabus' | 'booklist' | 'ptm' | 'behavior' | 'staffmeetings' | 'papers' | 'teacherdiary';

// Three themes ship with the app. Espresso is the smoked-glass dark theme; its
// styles are all scoped under [data-theme="espresso"] in espresso-theme.css.
type ThemeId = 'light' | 'dark' | 'espresso';

const adminNavItems: { label: string; icon: typeof LayoutDashboard; view: View }[] = [
  { label: 'Dashboard', icon: LayoutDashboard, view: 'dashboard' },
  { label: 'Approval Center', icon: ClipboardCheck, view: 'approvals' },
  { label: 'Parent Inbox', icon: Mail, view: 'parentinbox' },
  { label: 'New Admission', icon: UserPlus, view: 'admission' },
  { label: 'Search Student', icon: Search, view: 'students' },
  { label: 'Search Section', icon: Users, view: 'sections' },
  { label: 'Promote Students', icon: GraduationCap, view: 'promotions' },
  { label: 'Withdraw Students', icon: UserRoundX, view: 'withdrawals' },
  { label: 'Issue Certificate', icon: FileBadge2, view: 'certificates' },
  { label: 'Behavior & Complaints', icon: ClipboardList, view: 'behavior' },
  { label: 'Daily Attendance', icon: CalendarCheck2, view: 'attendance' },
  { label: 'Half-Day Gate Pass', icon: DoorOpen, view: 'halfday' },
  { label: 'Send Absentee WhatsApp SMS', icon: MessageCircle, view: 'sms' },
  { label: 'PTM', icon: CalendarCheck, view: 'ptm' },
  { label: 'Media Approvals', icon: Images, view: 'gallery' },
  { label: 'Homework', icon: BookOpenCheck, view: 'homework' },
  { label: 'Live Classes', icon: Video, view: 'liveclasses' },
  { label: 'Booklist & Uniform', icon: BookMarked, view: 'booklist' },
  { label: 'Syllabus Tracker', icon: BookOpenCheck, view: 'syllabus' },
  { label: 'Teacher Diary & Copy Audit', icon: NotebookPen, view: 'teacherdiary' },
  { label: 'Question Papers', icon: FileText, view: 'papers' },
  { label: 'Examination', icon: NotebookPen, view: 'exams' },
  { label: 'Staff Management', icon: UsersRound, view: 'staff' },
  { label: 'Staff Meetings', icon: UsersRound, view: 'staffmeetings' },
  { label: 'Fee Management', icon: Coins, view: 'fees' },
  { label: 'Finance', icon: Wallet, view: 'finance' },
  { label: 'Reports', icon: ClipboardCheck, view: 'reports' },
  { label: 'Other Information', icon: BookOpenCheck, view: 'other' },
  { label: 'User Accounts', icon: Shield, view: 'users' },
  { label: 'Audit Logs & Backup', icon: ScrollText, view: 'audit' },
  { label: 'System Setup', icon: Settings2, view: 'setup' },
  { label: 'Settings', icon: Settings, view: 'settings' },
  { label: 'Utility & Tools', icon: Wrench, view: 'utility' },
];

// The sidebar reads as six labeled sections. Each section lists its views in order;
// the renderer keeps only the ones the signed-in role's menu already carries, so the
// grouping changes what items are called, never who can see them.
const NAV_SECTIONS: { label: string; views: View[] }[] = [
  { label: 'Overview', views: ['dashboard', 'myattendance', 'approvals', 'parentinbox'] },
  { label: 'Students & Admissions', views: ['admission', 'students', 'sections', 'promotions', 'withdrawals', 'certificates', 'behavior'] },
  { label: 'Attendance & Communication', views: ['attendance', 'halfday', 'sms', 'ptm', 'gallery'] },
  { label: 'Academics & Exams', views: ['homework', 'liveclasses', 'booklist', 'syllabus', 'teacherdiary', 'papers', 'exams'] },
  { label: 'Staff & Finance', views: ['staff', 'staffmeetings', 'fees', 'finance'] },
  { label: 'Reports & System', views: ['reports', 'other', 'users', 'audit', 'setup', 'settings', 'utility'] },
];

// The accountant shares the administrator's workspace but with a narrower menu: the four
// modules the accounts office must not reach (Live Classes, Promote Students, User
// Accounts, System Setup) are removed, along with Issue Certificate, which they may only
// view and print. Everything else stays as the administrator sees it.
const ACCOUNTANT_HIDDEN_VIEWS: View[] = ['liveclasses', 'promotions', 'users', 'setup', 'certificates', 'approvals', 'audit', 'parentinbox', 'behavior', 'staffmeetings'];
const accountantNavItems: { label: string; icon: typeof LayoutDashboard; view: View }[] =
  adminNavItems.filter((item) => !ACCOUNTANT_HIDDEN_VIEWS.includes(item.view));

// The office counter keeps the widest working menu of the three: everything the
// administrator sees except Finance, Promote Students, User Accounts and System Setup.
// Issue Certificate stays on the menu because the counter may look a released certificate
// up and print it — the screen itself is view-and-print only for this role.
const OFFICE_ASSISTANT_HIDDEN_VIEWS: View[] = ['finance', 'promotions', 'users', 'setup', 'approvals', 'audit', 'parentinbox'];
const officeAssistantNavItems: { label: string; icon: typeof LayoutDashboard; view: View }[] =
  adminNavItems.filter((item) => !OFFICE_ASSISTANT_HIDDEN_VIEWS.includes(item.view));

// Each sidebar entry gets its 3D glossy twin by view, so Classic mode can simply not
// render it and the original outline icon shows through.
const viewGlossyIcons: Record<View, GlossyIconName> = {
  dashboard: 'dashboard', students: 'students', admission: 'admission', sections: 'sections',
  attendance: 'attendance', halfday: 'halfday', homework: 'homework', liveclasses: 'liveclasses', gallery: 'gallery',
  sms: 'sms', fees: 'fees', staff: 'staff', exams: 'exams', finance: 'finance', utility: 'utility',
  promotions: 'promotions', withdrawals: 'withdrawals', certificates: 'certificates', other: 'other',
  reports: 'reports', users: 'users', setup: 'setup', settings: 'settings', myattendance: 'myattendance',
  approvals: 'receive', audit: 'ledger', parentinbox: 'receive', syllabus: 'homework', booklist: 'students', ptm: 'attendance', behavior: 'attendance', staffmeetings: 'staff', papers: 'exams', teacherdiary: 'homework',
};

// A teacher works only in their own classes: the register, the homework diary, the gate pass
// desk, the classroom tools and their own examination setup. The school's records office, the
// fee counter and the payroll side are not on this menu at all, and the screens behind them
// are guarded below so a stale link or a word to the assistant cannot open them either.
const teacherNavItems: { label: string; icon: typeof LayoutDashboard; view: View }[] = [
  { label: 'Dashboard', icon: LayoutDashboard, view: 'dashboard' },
  { label: 'My Attendance', icon: MapPin, view: 'myattendance' },
  { label: 'Search Section', icon: Users, view: 'sections' },
  { label: 'Daily Attendance', icon: CalendarCheck2, view: 'attendance' },
  { label: 'Half-Day Gate Pass', icon: DoorOpen, view: 'halfday' },
  { label: 'Homework', icon: BookOpenCheck, view: 'homework' },
  { label: 'Live Classes', icon: Video, view: 'liveclasses' },
  { label: 'Media Approvals', icon: Images, view: 'gallery' },
  { label: 'Examination', icon: NotebookPen, view: 'exams' },
  { label: 'Question Papers', icon: FileText, view: 'papers' },
  { label: 'Syllabus Tracker', icon: BookOpenCheck, view: 'syllabus' },
  { label: 'Booklist & Uniform', icon: BookMarked, view: 'booklist' },
  { label: 'PTM', icon: CalendarCheck, view: 'ptm' },
  { label: 'Behavior & Complaints', icon: ClipboardList, view: 'behavior' },
  { label: 'Staff Meetings', icon: UsersRound, view: 'staffmeetings' },
  { label: 'Teacher Diary', icon: NotebookPen, view: 'teacherdiary' },
  { label: 'Utility & Tools', icon: Wrench, view: 'utility' },
];

// Screens a teacher may not open, whether from the menu, the assistant or an old link.
const TEACHER_HIDDEN_VIEWS: View[] = [
  'students', 'admission', 'sms', 'fees', 'staff', 'finance', 'promotions',
  'withdrawals', 'certificates', 'other', 'reports', 'users', 'setup', 'settings',
  'approvals', 'audit', 'parentinbox',
];

// A family sees a portal, not a workspace. Its menu is built from this list alone, so the
// office screens are not on the family's menu at all — and every one of them is rewritten to
// the dashboard before it is rendered, so a stale link cannot open one either.
const portalNavItems: { label: string; icon: typeof LayoutDashboard; view: View }[] = [
  { label: 'Dashboard', icon: LayoutDashboard, view: 'dashboard' },
  { label: 'Attendance', icon: CalendarCheck2, view: 'attendance' },
  { label: 'Fee & Vouchers', icon: Coins, view: 'fees' },
  { label: 'Homework', icon: BookOpenCheck, view: 'homework' },
  { label: 'Live Classes', icon: Video, view: 'liveclasses' },
  { label: 'Media Gallery', icon: Images, view: 'gallery' },
  { label: 'Exams & Results', icon: NotebookPen, view: 'exams' },
  { label: 'Booklist & Uniform', icon: BookMarked, view: 'booklist' },
  { label: 'PTM', icon: CalendarCheck, view: 'ptm' },
  { label: 'Behavior', icon: ClipboardList, view: 'behavior' },
  { label: 'Timetable & Events', icon: CalendarDays, view: 'utility' },
];

const moduleCards: { title: string; description: string; icon: typeof UserPlus; tone: string; view: View }[] = [
  { title: 'Admissions', description: '7 new applications', icon: UserPlus, tone: 'sky', view: 'admission' },
  { title: 'Attendance', description: '94% present today', icon: CalendarCheck2, tone: 'mint', view: 'attendance' },
  { title: 'Absentee WhatsApp SMS', description: 'Review and send alerts', icon: MessageCircle, tone: 'sun', view: 'sms' },
  { title: 'Promotions', description: 'Review next year classes', icon: GraduationCap, tone: 'peach', view: 'promotions' },
  { title: 'Fee Management', description: 'Collect fees and track dues', icon: Coins, tone: 'mint', view: 'fees' },
  { title: 'Certificates', description: 'Issue, approve and print', icon: FileBadge2, tone: 'lilac', view: 'certificates' },
];

// The six queues the approval centre watches, counted for the dashboard widget. The numbers
// come from the same call the centre itself uses, so the two never disagree.
const approvalTiles: { key: keyof Omit<PendingApprovalCounts, 'total'>; label: string; icon: typeof LayoutDashboard }[] = [
  { key: 'concessions', label: 'Fee concessions', icon: Percent },
  { key: 'gate_passes', label: 'Half-day passes', icon: DoorOpen },
  { key: 'live_classes', label: 'Live classes', icon: Video },
  { key: 'gallery', label: 'Media approvals', icon: Images },
  { key: 'withdrawals', label: 'Withdrawals & SLC', icon: UserRoundX },
  { key: 'certificates', label: 'Certificates', icon: FileBadge2 },
];

function App() {
  // A certificate's QR code opens this app with the certificate number and its printed
  // code in the address. That check happens before anything else — including before the
  // sign-in screen — because the person holding the paper has no account here.
  const [verification, setVerification] = useState(() => readVerificationRequest(window.location.search));

  if (verification) {
    return (
      <CertificateVerificationPage
        initialNumber={verification.number}
        initialCode={verification.code}
        onClose={() => setVerification(null)}
      />
    );
  }

  return <AuthProvider><ClassSectionProvider><SchoolDataProvider><SessionProvider><AppInner /></SessionProvider></SchoolDataProvider></ClassSectionProvider></AuthProvider>;
}

function AppInner() {
  const { profile, loading: authLoading, signOut, refreshProfile } = useAuth();
  const { students, attendance, loading, error: dataError, refresh, addStudent: addStudentRecord } = useSchoolData();
  const [view, setView] = useState<View>('dashboard');
  // The mobile skin below 768px is rendered by MobilePortalShell; desktop and the
  // administrator workspace never mount it.
  const isMobile = useIsMobile();
  const [searchTerm, setSearchTerm] = useState('');
  // The Send Notice window is owned by the shell rather than by each screen, so the
  // same notice can be raised from the top bar, from a search result, or from a list.
  const [noticeRequest, setNoticeRequest] = useState<{ student: Student; context: NoticeContext } | null>(null);
  const [noticeSearchOpen, setNoticeSearchOpen] = useState(false);
  const [toast, setToast] = useState('');
  // A "Check with AI" press from the vault or the marks sheet lands here; both
  // assistant mounts receive it, so the panel opens in Paper Checking Mode from
  // whichever shell the signed-in role sees.
  const [paperCheckRequest, setPaperCheckRequest] = useState<PaperCheckRequest | null>(null);
  const openPaperCheck = (request: Omit<PaperCheckRequest, 'nonce'> & { nonce?: number }) =>
    setPaperCheckRequest({ ...request, nonce: request.nonce ?? Date.now() });
  const [showProfile, setShowProfile] = useState(false);
  const [showPassword, setShowPassword] = useState(false);
  const [credentials, setCredentials] = useState<PortalCredentials[] | null>(null);
  const [welcome, setWelcome] = useState<{ welcome: AdmissionWelcome; noticeError: string | null } | null>(null);
  const [waitingAlerts, setWaitingAlerts] = useState(0);
  const [waitingHomeworkAlerts, setWaitingHomeworkAlerts] = useState(0);
  const [pendingGallery, setPendingGallery] = useState(0);
  // Every decision the school is waiting on, across all six queues, for the sidebar badge and
  // the dashboard widget. Only an administrator can see either, so nobody else asks for it.
  const [pendingApprovals, setPendingApprovals] = useState<PendingApprovalCounts | null>(null);
  const [alertCountToken, setAlertCountToken] = useState(0);
  const [locked, setLocked] = useState(false);
  const [minimized, setMinimized] = useState(false);
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false);
  const [theme, setTheme] = useState<ThemeId>(() => {
    const saved = window.localStorage.getItem('schooldesk_theme');
    return saved === 'dark' || saved === 'espresso' ? saved : 'light';
  });
  const [iconTheme, setIconTheme] = useState<'3d' | 'classic'>(() => (window.localStorage.getItem('schooldesk_icon_theme') === 'classic' ? 'classic' : '3d'));
  const [accent, setAccent] = useState<AccentId>(() => {
    const saved = window.localStorage.getItem('schooldesk_accent');
    return saved === 'olive' || saved === 'navy' || saved === 'emerald' ? saved : 'teal';
  });
  const [collapsedSections, setCollapsedSections] = useState<Record<string, boolean>>({});
  const canSendAlerts = profile?.role === 'admin' || ['teacher', 'office_assistant'].includes(profile?.role ?? '');
  // The daily birthday check runs for the administrator, the accountant and teachers.
  const canCheckBirthdays = profile?.role === 'admin' || profile?.role === 'teacher' || profile?.role === 'accountant';
  const birthdayWishes = useBirthdayWishes({ userId: profile?.id ?? null, enabled: canCheckBirthdays });
  const toggleTheme = () => setTheme((current) => (current === 'espresso' ? 'light' : current === 'dark' ? 'espresso' : 'dark'));
  const toggleIconTheme = () => setIconTheme((current) => (current === '3d' ? 'classic' : '3d'));

  useEffect(() => {
    document.documentElement.setAttribute('data-theme', theme);
    window.localStorage.setItem('schooldesk_theme', theme);
  }, [theme]);

  useEffect(() => {
    window.localStorage.setItem('schooldesk_icon_theme', iconTheme);
  }, [iconTheme]);

  // The accent palette is a document-level attribute so every colour in the stylesheet
  // follows it live, with no re-render of the screens themselves.
  useEffect(() => {
    document.documentElement.setAttribute('data-accent', accent);
    window.localStorage.setItem('schooldesk_accent', accent);
  }, [accent]);

  // The sidebar badge shows how many absentee and homework alerts are still waiting.
  useEffect(() => {
    if (!canSendAlerts) return;
    let cancelled = false;
    void (async () => {
      const [absentees, homeworkAlerts] = await Promise.all([
        fetchAbsenteeQueue(todayKey()),
        fetchQueuedHomeworkAlertCount(),
      ]);
      if (cancelled) return;
      setWaitingAlerts(absentees.entries.filter((entry) => entry.status === 'queued').length);
      setWaitingHomeworkAlerts(homeworkAlerts);
    })();
    return () => { cancelled = true; };
  }, [canSendAlerts, view, alertCountToken]);

  // The administrator's sidebar shows how many shared photos and videos are still waiting
  // for approval, so the queue is never forgotten.
  useEffect(() => {
    if (profile?.role !== 'admin') return;
    let cancelled = false;
    void (async () => {
      const count = await fetchPendingGalleryCount();
      if (!cancelled) setPendingGallery(count);
    })();
    return () => { cancelled = true; };
  }, [profile?.role, view, alertCountToken]);

  // The same refresh covers the unified approval badge and the dashboard widget, so a decision
  // made on any screen is reflected the next time the shell looks at the queues.
  useEffect(() => {
    if (profile?.role !== 'admin') { setPendingApprovals(null); return; }
    let cancelled = false;
    void (async () => {
      const counts = await fetchPendingApprovalCounts();
      if (!cancelled) setPendingApprovals(counts);
    })();
    return () => { cancelled = true; };
  }, [profile?.role, view, alertCountToken]);

  const openNotice = (student: Student, context: NoticeContext) => setNoticeRequest({ student, context });
  const refreshAlertCount = () => setAlertCountToken((current) => current + 1);
  const addCredentials = (items: PortalCredentials[]) => setCredentials((prev) => [...(prev ?? []), ...items]);
  const addAdmissionWelcome = (result: { welcome: AdmissionWelcome; noticeError: string | null }) => setWelcome(result);

  useEffect(() => { if (dataError) setToast(dataError); }, [dataError]);
  useEffect(() => { if (toast) { const timer = window.setTimeout(() => setToast(''), 3000); return () => window.clearTimeout(timer); } }, [toast]);

  const counts = useMemo(() => ({
    present: attendance.filter((item) => item.status === 'present').length,
    absent: attendance.filter((item) => item.status === 'absent').length,
    late: attendance.filter((item) => item.status === 'late').length,
    active: students.filter((student) => student.status === 'active').length,
  }), [attendance, students]);

  const filteredStudents = students.filter((student) => `${student.full_name} ${student.admission_number} ${student.class_name} ${student.section_name}`.toLowerCase().includes(searchTerm.toLowerCase()));

  const navigate = (nextView: View) => { setView(nextView); setSearchTerm(''); setMobileMenuOpen(false); };

  if (authLoading) {
    return <div className="auth-loading"><div className="brand-mark"><SchoolLogo alt="SchoolDesk" /></div><span>Loading…</span></div>;
  }

  if (!profile) {
    return <AuthPage />;
  }

  // Anyone who is not active is held out of the app: suspended, not currently working, or
  // has left. All three see the same message, because the reason is a matter for the office.
  if (profile.status !== 'active') {
    return (
      <div className="auth-loading">
        <ShieldCheck size={32} />
        <h2>Your account is not active</h2>
        <p>Please contact the school administrator about your account.</p>
        <button className="primary-button" onClick={() => void signOut()}>Sign out</button>
      </div>
    );
  }

  const staffRoles: UserRole[] = ['teacher', 'office_assistant', 'accountant', 'support_staff'];
  const isStaff = staffRoles.includes(profile.role);
  const isAccountant = profile.role === 'accountant';
  const isOfficeAssistant = profile.role === 'office_assistant';
  const isTeacher = profile.role === 'teacher';
  // Each restricted role keeps its own, shorter copy of the administrator's menu.
  const roleNavItems = profile.role === 'admin'
    ? adminNavItems
    : isAccountant ? accountantNavItems
      : isOfficeAssistant ? officeAssistantNavItems
        : isTeacher ? teacherNavItems
          : isStaff ? teacherNavItems : [];
  const isPortalRole = profile.role === 'parent' || profile.role === 'student' || profile.role === 'student_parent';
  const title = (isPortalRole ? portalNavItems : roleNavItems).find((item) => item.view === view)?.label
    ?? (view === 'myattendance' ? 'My Attendance' : 'Dashboard');

  const initials = profile.full_name.split(' ').map((w) => w[0]).join('').slice(0, 2);

  // A gate pass, a fee structure edit and a certificate release are the three decisions the
  // accounts office is not allowed to make on its own, so each screen is told the role and
  // turns the relevant control off rather than relying on the menu alone. A teacher reads the
  // gate pass desk the same way — the pass itself is raised and released by the office.
  const canApproveGatePass = canApproveGatePassRole(profile.role) && !isTeacher;

  const addStudent = async (student: AdmissionFormState, records: InformationRecord[]) => {
    const result = await addStudentRecord(student, records);
    setToast(result.message);
    if (result.ok) navigate('students');
    return result;
  };

  if (profile.force_password_change) {
    return (
      <div className="app-shell">
        <main className="main-content" style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', minHeight: '100vh' }}>
          <ChangePasswordModal
            forced
            onClose={async () => { await refreshProfile(); }}
            onToast={setToast}
          />
        </main>
      </div>
    );
  }

  if (profile.role === 'parent' || profile.role === 'student' || profile.role === 'student_parent') {
    const portalShell = (
      <div className="app-shell">
        <aside className="sidebar">
          <div className="brand"><div className="brand-mark"><SchoolLogo alt="SchoolDesk" /></div><span>School<span className="brand-accent">Desk</span></span></div>
          <NeonClock />
          <p className="nav-label">Student / Parent portal</p>
          <nav className="portal-tab-nav">
            {portalNavItems.map((item) => <NavButton key={item.view} item={item} active={view === item.view} onClick={navigate} iconTheme={iconTheme} />)}
            <button className="nav-button" onClick={() => setShowPassword(true)}><KeyRound size={18} /><span>Change password</span></button>
          </nav>
          <div className="sidebar-footer"><button className="settings-link" onClick={() => void signOut()}><LogOut size={17} /> Sign out</button></div>
        </aside>
        <main className="main-content">
          <header className="topbar"><div className="breadcrumb"><span>SchoolDesk</span><span className="crumb-separator">/</span><strong>{title}</strong></div><div className="topbar-actions"><IconThemeToggleButton iconTheme={iconTheme} onToggle={toggleIconTheme} compact /><ThemeToggleButton theme={theme} onToggle={toggleTheme} compact /><div className="profile-wrap"><button className="profile-button" onClick={() => setShowProfile(!showProfile)}><div className="profile-avatar">{initials}</div><span><small>Welcome</small><strong>{profile.full_name}</strong></span><ChevronDown size={16} /></button>{showProfile && <div className="profile-menu"><strong>{profile.full_name}</strong><button onClick={() => { setShowProfile(false); setShowPassword(true); }}><KeyRound size={14} /> Change password</button><button onClick={() => void signOut()}><LogOut size={14} /> Sign out</button></div>}</div></div></header>
          <PortalDashboard onToast={setToast} view={asPortalView(view)} />
          {toast && <div className="toast"><Check size={17} /> {toast}</div>}
          {showPassword && <ChangePasswordModal onClose={() => setShowPassword(false)} onToast={setToast} />}
          <SchoolAssistant onNavigate={(next) => navigate(next as View)} onToast={setToast} checkRequest={paperCheckRequest} />
        </main>
      </div>
    );

    if (isMobile) {
      return (
        <MobilePortalShell
          profile={profile}
          roleLabel={profile.role === 'student' ? 'Student Portal' : 'Parent Portal'}
          navItems={portalNavItems.map((item) => ({ label: item.label, icon: item.icon, view: item.view }))}
          activeView={view}
          onNavigate={(next) => navigate(next as View)}
          onSignOut={() => void signOut()}
          onChangePassword={() => setShowPassword(true)}
          isPortal
          welcomeSubtitle={`${profile.full_name} · attendance, homework, fees and results in one place.`}
          welcomeAction={{ label: 'Request a correction', onClick: () => setToast('Ask the school office to correct any detail that looks wrong.') }}
          headerExtras={(
            <div className="pm-header-tools">
              <NotificationBell active={waitingAlerts > 0 || waitingHomeworkAlerts > 0} />
              <SessionSwitcher />
            </div>
          )}
        >
          <div className="pm-bridge">{portalShell}</div>
        </MobilePortalShell>
      );
    }

    return portalShell;
  }

  const showAdminUsers = view === 'users' && profile.role === 'admin';
  const showStaffManagement = view === 'staff' && (profile.role === 'admin' || isOfficeAssistant || isAccountant);
  // Administrators and the school's own staff share the operational modules.
  const isWorkspaceUser = profile.role === 'admin' || isStaff;
  const showExamination = view === 'exams' && isWorkspaceUser;
  // The Paper Vault is for the four school roles; support staff and the family portal never reach it.
  const showPapers = view === 'papers' && ['admin', 'teacher', 'office_assistant', 'accountant'].includes(profile.role);
  const showHomework = view === 'homework' && isWorkspaceUser;
  const showLiveClasses = view === 'liveclasses' && isWorkspaceUser;
  const showGallery = view === 'gallery' && isWorkspaceUser;
  const showFinance = view === 'finance' && isWorkspaceUser && !isOfficeAssistant;
  const showUtility = view === 'utility' && isWorkspaceUser;
  const showCertificates = view === 'certificates' && isWorkspaceUser && !isAccountant;
const showBehavior = view === 'behavior' && isWorkspaceUser && !isAccountant;
  const showStaffMeetings = view === 'staffmeetings' && isWorkspaceUser && !isAccountant;
  const showTeacherDiary = view === 'teacherdiary' && isWorkspaceUser;
  const showSystemSetup = view === 'setup' && profile.role === 'admin';
  // The approval centre and the activity trail are the administrator's alone: the menu leaves
  // them out for every other role, and the screen behind them refuses a non-administrator too.
  const showApprovals = view === 'approvals' && profile.role === 'admin';
  const showAudit = view === 'audit' && profile.role === 'admin';
  // A screen a restricted role's menu leaves out — reached from the assistant or a stale
  // link — falls back to the dashboard instead of opening where the role must not go.
  const shownView: View = (isOfficeAssistant && OFFICE_ASSISTANT_HIDDEN_VIEWS.includes(view))
    || (isTeacher && TEACHER_HIDDEN_VIEWS.includes(view))
    ? 'dashboard'
    : view;
  // The mobile bottom bar keeps the four most-used destinations for the signed-in role,
  // with a "More" button that opens the full sidebar as a drawer. It only re-uses the
  // role's existing menu entries, so what a role cannot see stays unreachable there too.
  const bottomNavTargets: { view: View; label: string }[] = [
    { view: 'dashboard', label: 'Home' },
    { view: 'attendance', label: 'Attendance' },
    { view: 'homework', label: 'Homework' },
    { view: 'fees', label: 'Fees' },
    { view: 'students', label: 'Students' },
  ];
  const bottomNavItems = bottomNavTargets
    .map((target) => { const item = roleNavItems.find((candidate) => candidate.view === target.view); return item ? { ...item, label: target.label } : null; })
    .filter((item): item is typeof adminNavItems[number] => item !== null)
    .slice(0, 4);

  const workspaceShell = (
    <div className="app-shell">
      <div className={`sidebar-overlay${mobileMenuOpen ? ' open' : ''}`} onClick={() => setMobileMenuOpen(false)} />
      <aside className={`sidebar${minimized ? ' minimized' : ''}${mobileMenuOpen ? ' mobile-open' : ''}`}>
        <button className="sidebar-close" type="button" aria-label="Close menu" onClick={() => setMobileMenuOpen(false)}><X size={18} /></button>
        <div className="brand"><div className="brand-mark"><SchoolLogo alt="SchoolDesk" /></div><span>School<span className="brand-accent">Desk</span></span></div>
        <NeonClock />
        {NAV_SECTIONS.map((section, sectionIndex) => {
          const items = roleNavItems.filter((item) => section.views.includes(item.view));
          if (items.length === 0) return null;
          const isOpen = !collapsedSections[section.label];
          return (
            <Fragment key={section.label}>
              <button
                type="button"
                className={`nav-label nav-collapse${isOpen ? ' open' : ''}${sectionIndex === 0 ? '' : ' nav-label-spaced'}`}
                onClick={() => setCollapsedSections((current) => ({ ...current, [section.label]: !current[section.label] }))}
                aria-expanded={isOpen}
              >
                {section.label}
                <ChevronDown size={13} />
              </button>
              <div className={`nav-collapse-body${isOpen ? ' open' : ''}`}>
                <nav>
                  {items.map((item) => <NavButton key={item.view} item={item} active={view === item.view} onClick={navigate} iconTheme={iconTheme} badge={item.view === 'sms' ? waitingAlerts : item.view === 'homework' ? waitingHomeworkAlerts : item.view === 'gallery' ? pendingGallery : item.view === 'approvals' ? pendingApprovals?.total ?? 0 : 0} />)}
                  {section.label === 'Reports & System' && <button className="nav-button" onClick={() => void signOut()}><LogOut size={18} /><span>Sign out</span></button>}
                </nav>
              </div>
            </Fragment>
          );
        })}
      </aside>

      <main className="main-content">
        <header className="topbar"><button className="mobile-menu-btn" type="button" aria-label="Open menu" onClick={() => { setMobileMenuOpen(true); setCollapsedSections({}); }}><Menu size={18} /><span>Menu</span></button><div className="breadcrumb mr-3"><span>SchoolDesk</span><span className="crumb-separator">/</span><strong>{title}</strong></div><div className="topbar-actions"><SessionSwitcher /><button className="icon-button" aria-label="Send a student notice" title="Send a student notice" onClick={() => setNoticeSearchOpen(true)}><Search size={20} /></button><BirthdayNavButton count={birthdayWishes.birthdays.length} onClick={birthdayWishes.openBirthdays} /><PrivacyEyeButton /><NotificationBell active={isWorkspaceUser && (waitingAlerts > 0 || waitingHomeworkAlerts > 0 || pendingGallery > 0 || (pendingApprovals?.total ?? 0) > 0)} /><div className="profile-wrap"><button className="profile-button" onClick={() => setShowProfile(!showProfile)}><ProfileAvatar photoUrl={profile.photo_url} name={profile.full_name} /><span><small>Signed in</small><strong>{profile.full_name}</strong></span><ChevronDown size={16} /></button>{showProfile && <div className="profile-menu"><strong>{profile.full_name}</strong><ProfilePhotoPicker onToast={setToast} size="sm" /><button onClick={() => { setShowProfile(false); setShowPassword(true); }}><KeyRound size={14} /> Change password</button><button onClick={() => void signOut()}><LogOut size={14} /> Sign out</button></div>}</div><div className="utility-bar" role="group" aria-label="Window controls"><IconThemeToggleButton iconTheme={iconTheme} onToggle={toggleIconTheme} /><ThemeToggleButton theme={theme} onToggle={toggleTheme} /><button className="utility-bar-btn" type="button" onClick={() => setLocked(true)} title="Lock Screen" aria-label="Lock Screen"><Lock size={15} /><span>Lock Screen</span></button><button className="utility-bar-btn" type="button" onClick={() => setMinimized(v => !v)} title="Minimize sidebar" aria-label="Minimize">{minimized ? <PanelLeftOpen size={15} /> : <PanelLeftClose size={15} />}<span>Minimize</span></button></div></div></header>
        {shownView === 'dashboard' && isStaff ? <TeacherDashboard onNavigate={(v) => navigate(v as View)} onToast={setToast} /> : shownView === 'myattendance' && isStaff ? <div className="page"><StaffCheckInCard onToast={setToast} /></div> : shownView === 'dashboard' && theme === 'espresso' ? <EspressoDashboard students={students} counts={counts} loading={loading} onNavigate={navigate} pendingApprovals={profile.role === 'admin' ? pendingApprovals : null} onToast={setToast} canEditWall={['admin', 'office_assistant', 'accountant'].includes(profile.role)} /> : shownView === 'dashboard' ? <Dashboard students={students} counts={counts} loading={loading} onNavigate={navigate} theme={theme} iconTheme={iconTheme} pendingApprovals={profile.role === 'admin' ? pendingApprovals : null} onToast={setToast} canEditWall={['admin', 'office_assistant', 'accountant'].includes(profile.role)} /> : showAdminUsers ? <AdminPanel onToast={setToast} /> : showApprovals ? <ApprovalCenter onToast={setToast} onOpenModule={(next) => navigate(next as View)} /> : showAudit ? <AuditLogBackupPanel onToast={setToast} /> : showStaffManagement ? <StaffManagement onToast={setToast} /> : showExamination ? <ExaminationModule students={students} onToast={setToast} onRefresh={refresh} onCheckWithAi={openPaperCheck} /> : showPapers ? <QuestionPaperModule onToast={setToast} onCheckWithAi={(request) => openPaperCheck(request)} /> : showHomework ? <HomeworkModule students={students} onToast={setToast} onQueueChanged={refreshAlertCount} /> : showLiveClasses ? <LiveClassesModule onToast={setToast} /> : showGallery ? <GalleryModule onToast={setToast} onPendingChanged={refreshAlertCount} /> : showFinance ? <FinanceModule onToast={setToast} /> : showUtility ? <UtilityToolsModule onToast={setToast} students={students} onOpenTemplates={() => navigate('settings')} /> : showCertificates ? <IssueStudentCertificateModule students={students} onToast={setToast} /> : showSystemSetup ? <SystemSetupModule onToast={setToast} iconTheme={iconTheme} /> : shownView === 'parentinbox' && profile.role === 'admin' ? <div className="page module-page"><div className="module-heading"><div><span className="eyebrow">Private — Admin only</span><h1>Parent Inbox</h1><p>Messages sent by parents directly to the Principal.</p></div></div><AdminParentInbox onToast={setToast} /></div> : shownView === 'syllabus' ? <div className="page module-page"><div className="module-heading"><div><span className="eyebrow">Syllabus Tracker</span><h1>Syllabus Completion</h1><p>{isTeacher ? 'Update your syllabus progress for each class and subject.' : 'Track syllabus completion across all classes.'}</p></div></div>{isTeacher ? <TeacherSyllabusPanel onToast={setToast} /> : <AdminSyllabusOverview onToast={setToast} />}<TermSyllabusReadOnly className={isTeacher ? null : undefined} /></div> : showBehavior ? <BehaviorModule onToast={setToast} /> : showStaffMeetings ? <StaffMeetingModule onToast={setToast} /> : showTeacherDiary ? <TeacherDiaryModule onToast={setToast} /> : shownView === 'booklist' ? <div className="page module-page"><div className="module-heading"><div><span className="eyebrow">School Books</span><h1>School Syllabus & Books</h1><p>The prescribed booklist for every class and subject.</p></div></div><SchoolBooklistPanel onToast={setToast} /></div> : shownView === 'ptm' ? <div className="page module-page"><div className="module-heading"><div><span className="eyebrow">Parent-Teacher Meetings</span><h1>PTM Management</h1><p>Schedule meetings, record attendance and print summaries.</p></div></div><PtmModule students={students} onToast={setToast} /></div> : <ModuleView view={shownView} title={title} students={students} filteredStudents={filteredStudents} attendance={attendance} searchTerm={searchTerm} setSearchTerm={setSearchTerm} onAddStudent={addStudent} onCreatedLogin={addCredentials} onAdmissionSaved={addAdmissionWelcome} onRefresh={refresh} onToast={setToast} onAlertsChanged={refreshAlertCount} onSendNotice={openNotice} canApproveGatePass={canApproveGatePass} onToggleTheme={toggleTheme} setTheme={setTheme} loading={loading} loadError={dataError} />}
        {toast && <div className="toast"><Check size={17} /> {toast}</div>}
        <nav className="mobile-bottom-nav" aria-label="Quick navigation">
          {bottomNavItems.map((item) => { const Icon = item.icon; return <button key={item.view} className={view === item.view ? 'active' : ''} onClick={() => navigate(item.view)}><Icon size={20} /><span>{item.label}</span></button>; })}
          <button onClick={() => { setMobileMenuOpen(true); setCollapsedSections({}); }}><Menu size={20} /><span>More</span></button>
        </nav>
        {credentials && <CredentialsModal credentials={credentials} onClose={() => setCredentials(null)} />}
        {welcome && <AdmissionWelcomeModal welcome={welcome.welcome} noticeError={welcome.noticeError} onClose={() => setWelcome(null)} onToast={setToast} />}
        {showPassword && <ChangePasswordModal onClose={() => setShowPassword(false)} onToast={setToast} />}
        {noticeSearchOpen && <NoticeStudentPicker students={students} onClose={() => setNoticeSearchOpen(false)} onPick={(student) => { setNoticeSearchOpen(false); openNotice(student, 'general'); }} />}
        {noticeRequest && <SendStudentNoticeModal student={noticeRequest.student} context={noticeRequest.context} senderName={profile.full_name} onClose={() => setNoticeRequest(null)} onToast={setToast} />}
        {locked && <LockScreen fullName={profile.full_name} onUnlock={() => setLocked(false)} onSignOut={() => void signOut()} />}
        <ContentProtectionGuard />
        {birthdayWishes.open && <BirthdayWishesModal people={birthdayWishes.birthdays} viewerName={profile.full_name} onClose={birthdayWishes.closeBirthdays} />}
        <SchoolAssistant onNavigate={(next) => navigate(next as View)} onToast={setToast} checkRequest={paperCheckRequest} />
      </main>
    </div>
  );

  // Administrators keep the full desktop workspace on every screen size.
  if (isMobile && profile.role !== 'admin') {
    return (
      <MobilePortalShell
        profile={profile}
        roleLabel={isTeacher ? 'Teacher' : isAccountant ? 'Accountant' : isOfficeAssistant ? 'Office Assistant' : 'Staff'}
        navItems={roleNavItems.map((item) => ({ label: item.label, icon: item.icon, view: item.view }))}
        activeView={view}
        onNavigate={(next) => navigate(next as View)}
        onSignOut={() => void signOut()}
        onChangePassword={() => setShowPassword(true)}
        isPortal={false}
        welcomeSubtitle={`${profile.full_name} · your modules and daily tools, always in sync with the school.`}
        headerExtras={(
          <div className="pm-header-tools">
            <NotificationBell active={isWorkspaceUser && (waitingAlerts > 0 || waitingHomeworkAlerts > 0 || pendingGallery > 0 || (pendingApprovals?.total ?? 0) > 0)} />
            <SessionSwitcher />
          </div>
        )}
      >
        <div className="pm-bridge">{workspaceShell}</div>
      </MobilePortalShell>
    );
  }

  return workspaceShell;
}

// The top bar action needs a student before a notice can be written, so it opens a
// short roster search rather than jumping to another screen.
function NoticeStudentPicker({ students, onClose, onPick }: { students: Student[]; onClose: () => void; onPick: (student: Student) => void }) {
  const [term, setTerm] = useState('');
  const needle = term.trim().toLowerCase();
  const results = (needle
    ? students.filter((student) => `${student.full_name} ${student.admission_number} ${student.fathers_name ?? ''} ${student.class_name} ${student.section_name}`.toLowerCase().includes(needle))
    : students.filter((student) => student.status === 'active')
  ).slice(0, 60);
  return (
    <div className="notice-overlay" onClick={onClose}>
      <section className="notice-modal" onClick={(event) => event.stopPropagation()}>
        <div className="notice-preview-top">
          <div>
            <span className="eyebrow">SchoolDesk · Send notice</span>
            <h2 className="send-notice-heading">Who is the notice for?</h2>
            <small className="send-notice-sub">Search the roster, then choose the student.</small>
          </div>
          <button className="close-button" onClick={onClose} aria-label="Close"><X size={18} /></button>
        </div>
        <label className="template-search mt-4"><Search size={16} /><input autoFocus value={term} onChange={(event) => setTerm(event.target.value)} placeholder='Name, admission number, father’s name or class…' /></label>
        <ul className="send-notice-history-list">
          {results.map((student) => (
            <li key={student.id}>
              <div>
                <strong>{student.full_name}</strong>
                <small>{student.admission_number} · {[student.class_name, student.section_name].filter(Boolean).join(' · ')} · {student.fathers_name || student.guardian_name || '—'}</small>
              </div>
              <button type="button" className="primary-button" onClick={() => onPick(student)}><Send size={14} /> Send notice</button>
            </li>
          ))}
          {results.length === 0 ? <li><small>No student matches that search.</small></li> : null}
        </ul>
      </section>
    </div>
  );
}

function IconThemeToggleButton({ iconTheme, onToggle, compact }: { iconTheme: '3d' | 'classic'; onToggle: () => void; compact?: boolean }) {
  const is3d = iconTheme === '3d';
  const label = `Switch to ${is3d ? 'Classic' : '3D'} icons`;
  if (compact) {
    return <button className={`icon-button theme-toggle${is3d ? ' icon-theme-on' : ''}`} type="button" onClick={onToggle} title={label} aria-label={label}>{is3d ? <GlossyIcon name="dashboard" size={19} /> : <LayoutDashboard size={19} />}</button>;
  }
  return <button className={`utility-bar-btn${is3d ? ' icon-theme-on' : ''}`} type="button" onClick={onToggle} title={label} aria-label={label}>{is3d ? <GlossyIcon name="dashboard" size={16} /> : <LayoutDashboard size={15} />}<span>{is3d ? '3D Theme' : 'Classic'}</span></button>;
}

function ThemeToggleButton({ theme, onToggle, compact }: { theme: ThemeId; onToggle: () => void; compact?: boolean }) {
  const nextTheme: ThemeId = theme === 'dark' ? 'espresso' : theme === 'espresso' ? 'light' : 'dark';
  const label = `Switch to ${nextTheme === 'espresso' ? 'Ujala Espresso' : nextTheme} theme`;
  const Icon = theme === 'light' ? Moon : theme === 'espresso' ? Coffee : Sun;
  if (compact) {
    return <button className="icon-button theme-toggle" type="button" onClick={onToggle} title={label} aria-label={label}><Icon size={19} /></button>;
  }
  return <button className="utility-bar-btn" type="button" onClick={onToggle} title={label} aria-label={label}><Icon size={15} /><span>Theme</span></button>;
}

function NavButton({ item, active, badge, onClick, iconTheme }: { item: typeof adminNavItems[number]; active: boolean; badge?: number; onClick: (view: View) => void; iconTheme?: '3d' | 'classic' }) {
  const Icon = item.icon;
  const glossy = iconTheme === '3d' ? viewGlossyIcons[item.view] : undefined;
  return (
    <button className={`nav-button ${active ? 'active' : ''}`} onClick={() => onClick(item.view)}>
      <span className={`nav-icon-badge badge-${item.view}`}>{glossy ? <span className="nav-glossy-icon"><GlossyIcon name={glossy} size={24} /></span> : <Icon size={22} />}</span>
      <span className="nav-button-text">{item.label}</span>
      {badge ? <span className="nav-count">{badge}</span> : null}
    </button>
  );
}

function Dashboard({ students, counts, loading, onNavigate, theme, iconTheme, pendingApprovals, onToast, canEditWall }: { students: Student[]; counts: { present: number; absent: number; late: number; active: number }; loading: boolean; onNavigate: (view: View) => void; theme: ThemeId; iconTheme?: '3d' | 'classic'; pendingApprovals?: PendingApprovalCounts | null; onToast: (message: string) => void; canEditWall?: boolean }) {
  const glossy3d = iconTheme === '3d';
  const totalMarked = counts.present + counts.absent + counts.late;
  const presentPercent = totalMarked ? Math.round((counts.present / totalMarked) * 100) : 0;
  const recent = students.slice(0, 4);
  const [staffSummary, setStaffSummary] = useState<StaffAttendanceSummary | null>(null);
  useEffect(() => { void fetchStaffAttendanceSummary(todayKey()).then(setStaffSummary); }, []);
  return <div className="page dashboard-page"><HolidayTomorrowBanner /><WelcomeBanner theme={theme === 'espresso' ? 'dark' : theme} />
    <div className="stats-row"><StatCard label="Total students" value={loading ? '—' : counts.active.toString()} detail="Across 12 sections" tone="blue" icon={glossy3d ? <span className="stat-glossy-icon"><GlossyIcon name="staff" size={26} /></span> : <Users size={20} />} /><StatCard label="Present today" value={loading ? '—' : `${presentPercent}%`} detail={`${counts.present} students checked in`} tone="green" icon={glossy3d ? <span className="stat-glossy-icon"><GlossyIcon name="attendance" size={26} /></span> : <ShieldCheck size={20} />} /><StatCard label="New applications" value="07" detail="4 awaiting review" tone="yellow" icon={glossy3d ? <span className="stat-glossy-icon"><GlossyIcon name="admission" size={26} /></span> : <UserPlus size={20} />} /><StatCard label="Need attention" value={counts.absent.toString().padStart(2, '0')} detail="Absentees to follow up" tone="coral" icon={glossy3d ? <span className="stat-glossy-icon"><GlossyIcon name="reminders" size={26} /></span> : <Bell size={20} />} /><StatCard label="Staff checked in" value={staffSummary ? staffSummary.checkedIn.toString() : '—'} detail={`${staffSummary?.present ?? 0} present, ${staffSummary?.late ?? 0} late today`} tone="mint" icon={<CalendarCheck2 size={20} />} /></div>
    <WallOfFame canEdit={canEditWall ?? false} />
    <div className="section-heading"><div><span className="eyebrow">Quick actions</span><h2>Make today a little easier</h2></div><button className="text-button" onClick={() => onNavigate('other')}>View all tools <span>→</span></button></div>
    <div className="module-grid grid grid-cols-1 md:grid-cols-3 gap-4 items-stretch">{moduleCards.map((card) => <button className={`module-card ${card.tone} w-full min-w-0`} key={card.title} onClick={() => onNavigate(card.view)}><div className="module-icon">{glossy3d ? <span className="module-glossy-icon"><GlossyIcon name={viewGlossyIcons[card.view]} size={36} /></span> : <card.icon size={28} strokeWidth={1.8} />}</div><div className="module-content"><h3>{card.title}</h3><p>{card.description}</p></div><span className="card-arrow">↗</span></button>)}</div>
    <PrincipalMessageEditor onToast={onToast} />
    <AdminBroadcastComposer onToast={onToast} />
    {pendingApprovals ? <section className={`panel approval-widget${pendingApprovals.total > 0 ? ' has-work' : ''}`}><div className="panel-header"><div><span className="eyebrow">Principal&apos;s desk</span><h2>Pending approvals</h2></div><button className="text-button" onClick={() => onNavigate('approvals')}>Open approval center <span>→</span></button></div><p className="approval-widget-note">{pendingApprovals.total === 0 ? 'Nothing is waiting for your decision — every queue is clear.' : `${pendingApprovals.total} item${pendingApprovals.total === 1 ? '' : 's'} waiting across the school. Open a queue to decide it in one click.`}</p><div className="approval-widget-grid">{approvalTiles.map((tile) => <button key={tile.key} type="button" className={`approval-widget-tile${pendingApprovals[tile.key] > 0 ? ' has-work' : ''}`} onClick={() => onNavigate('approvals')}><span className="approval-widget-icon"><tile.icon size={16} /></span><strong>{pendingApprovals[tile.key]}</strong><small>{tile.label}</small></button>)}</div></section> : null}
    <div className="overview-grid"><section className="panel attendance-panel"><div className="panel-header"><div><span className="eyebrow">Today's overview</span><h2>Attendance snapshot</h2></div><button className="more-button" onClick={() => onNavigate('attendance')}><MoreHorizontal size={21} /></button></div><div className="attendance-content"><div className="donut-wrap"><div className="donut" style={{ '--present': `${totalMarked ? (counts.present / totalMarked) * 100 : 0}%`, '--absent': `${totalMarked ? (counts.absent / totalMarked) * 100 : 0}%` } as React.CSSProperties}><div className="donut-center"><strong>{presentPercent}%</strong><span>present</span></div></div></div><div className="attendance-copy"><div className="class-select"><span>Class 5-B</span><ChevronDown size={15} /></div><p className="attendance-intro">A bright start to the day. Keep it up!</p><div className="legend"><LegendDot color="mint" label="Present" value={counts.present} /><LegendDot color="coral" label="Absent" value={counts.absent} /><LegendDot color="yellow" label="Late" value={counts.late} /></div></div></div><button className="panel-link" onClick={() => onNavigate('attendance')}>Open attendance register <span>→</span></button></section><section className="panel activity-panel"><div className="panel-header"><div><span className="eyebrow">Roster pulse</span><h2>Recently added</h2></div><button className="text-button" onClick={() => onNavigate('students')}>View roster <span>→</span></button></div><div className="recent-list">{recent.length ? recent.map((student, index) => <div className="recent-item" key={student.id}><div className={`student-avatar avatar-${index % 4}`}>{student.full_name.split(' ').map((word) => word[0]).join('').slice(0, 2)}</div><div><strong>{student.full_name}</strong><span>{student.class_name} · Section {student.section_name}</span></div><span className="status-pill">Active</span></div>) : <p className="empty-state">Your newest students will appear here.</p>}</div><button className="add-student-button" onClick={() => onNavigate('admission')}><Plus size={17} /> Add a new student</button></section></div>
    <StickyNotesWidget onToast={onToast} />
  </div>;
}

function StatCard({ label, value, detail, tone, icon }: { label: string; value: string; detail: string; tone: string; icon: ReactNode }) { return <div className={`stat-card ${tone}`}><div className="stat-icon">{icon}</div><div><span>{label}</span><strong>{value}</strong><small>{detail}</small></div></div>; }
function LegendDot({ color, label, value }: { color: string; label: string; value: number }) { return <div className="legend-item"><i className={color} /><span>{label}</span><strong>{value}</strong></div>; }

function ModuleView({ view, title, students, filteredStudents, attendance, loading, loadError, searchTerm, setSearchTerm, onAddStudent, onCreatedLogin, onAdmissionSaved, onRefresh, onToast, onAlertsChanged, onSendNotice, canApproveGatePass, onToggleTheme, setTheme }: { view: View; title: string; students: Student[]; filteredStudents: Student[]; attendance: Attendance[]; loading: boolean; loadError: string | null; searchTerm: string; setSearchTerm: (value: string) => void; onAddStudent: (student: AdmissionFormState, records: InformationRecord[]) => Promise<AddStudentResult>; onCreatedLogin: (items: PortalCredentials[]) => void; onAdmissionSaved: (result: { welcome: AdmissionWelcome; noticeError: string | null }) => void; onRefresh: () => Promise<void>; onToast: (message: string) => void; onAlertsChanged: () => void; onSendNotice: (student: Student, context: NoticeContext) => void; canApproveGatePass: boolean; onToggleTheme: () => void; setTheme: (next: ThemeId) => void }) {
  const { profile } = useAuth();
  // A teacher reads the gate pass desk and never raises or releases a pass.
  const isTeacher = profile?.role === 'teacher';
  const [formOpen, setFormOpen] = useState(view === 'admission');
  const [form, setForm] = useState<AdmissionFormState>(() => createAdmissionForm(students));
  const [infoRecords, setInfoRecords] = useState<InformationRecord[]>([]);
  const [blankFormOpen, setBlankFormOpen] = useState(false);
  const [institution, setInstitution] = useState<InstitutionProfile | null>(null);
  // The blank copy prints the school header, so the profile is fetched the first time
  // the preview is opened rather than on every visit to this screen.
  useEffect(() => {
    if (!blankFormOpen || institution) return;
    void fetchInstitutionProfile().then(({ profile }) => setInstitution(profile));
  }, [blankFormOpen, institution]);
  const [siblingRules, setSiblingRules] = useState<SiblingDiscountRule[]>([]);
  const [structures, setStructures] = useState<FeeStructure[]>([]);
  useEffect(() => {
    void fetchSiblingDiscountRules().then((result) => setSiblingRules(result.rules));
    void fetchFeeStructures().then((result) => setStructures(result.structures));
  }, []);

  // The family groups for a brand new admission come from the roster as it stands, with
  // the form's guardian phone, CNIC and father name filled in for the student being added,
  // so a brother or sister already on the roll is found as the details are typed.
  const siblingContext = useMemo(() => {
    const candidate = { ...form, id: "" } as unknown as Student;
    return siblingContextFor({
      candidate,
      groups: findSiblingGroups([...students, candidate]),
      rules: siblingRules,
    });
  }, [students, form, siblingRules]);

  const familyLedger = useMemo(
    () => buildFamilyLedger(siblingContext.students, siblingContext.candidateIndex, siblingRules, structures),
    [siblingContext, siblingRules, structures],
  );

  const familyStatementInfo = useMemo<FamilyStatementInfo>(() => ({
    guardianName: form.guardian_name.trim() || form.fathers_name.trim(),
    guardianPhone: form.guardian_phone.trim() || form.father_contact_number.trim() || form.messaging_number.trim(),
    guardianCnic: form.guardian_cnic.trim() || form.fathers_cnic.trim(),
    preparedFor: form.full_name.trim(),
    matchedReason: siblingContext.matchedReason,
  }), [form, siblingContext.matchedReason]);
  const saveInfoRecord = async (draft: InformationDraft) => {
    const now = new Date().toISOString();
    setInfoRecords((current) => draft.id
      ? current.map((record) => (record.id === draft.id ? { ...record, information_type: draft.information_type, notes: draft.notes, updated_at: now } : record))
      : [{ id: crypto.randomUUID(), information_type: draft.information_type, notes: draft.notes, updated_at: now }, ...current]);
    return true;
  };
  const deleteInfoRecord = async (id: string) => {
    setInfoRecords((current) => current.filter((record) => record.id !== id));
    return true;
  };
  const clearAdmission = () => { setInfoRecords([]); setForm(createAdmissionForm(students)); };
  const saveAdmission = async (record: AdmissionFormState): Promise<boolean> => {
    const feeError = validateFeeFields(record);
    if (feeError) { onToast(feeError); return false; }
    const result = await onAddStudent(record, infoRecords);
    if (!result.ok || !result.student) return false;

    const saved = result.student;
    const contact = pickAdmissionContact(saved);

    // The family's portal account is the parent's, not the child's: the username is
    // the guardian's WhatsApp number, so every child from the same household shares
    // one sign-in. Administrators create logins; teachers are skipped quietly.
    let parentCredentials: { username: string; password: string } | null = null;
    if (profile?.role === "admin" && contact.number) {
      const username = parentUsernameFor(saved, contact.number);
      const password = generatePassword();
      const login = await ensureParentLogin({
        username,
        password,
        fullName: guardianNameFor(saved),
        studentId: saved.id,
        mobile: contact.display || contact.number,
      });
      if (!login.error) parentCredentials = { username: login.username, password };
      else onToast(`Admission saved. The parent portal login was not created: ${login.error}`);
    }

    // The child's own portal login keeps the admission number as its username. It is the
    // unified Student / Parent account, so the family it belongs to is linked straight away.
    const username = usernameFromAdmissionNumber(saved.admission_number);
    if (profile?.role === 'admin' && username.length >= 3) {
      const password = generatePassword();
      const { error } = await provisionPortalAccount({
        username,
        password,
        fullName: saved.full_name,
        role: 'student_parent',
        studentId: saved.id,
      });
      if (!error) {
        onCreatedLogin([{ username, password, fullName: saved.full_name, role: 'student_parent' }]);
      } else {
        onToast(`Student saved. The portal login was not created: ${error}`);
      }
    }

    // The portal notice and the WhatsApp welcome message that follow a first admission.
    const welcome = await prepareAdmissionWelcome(saved, parentCredentials, profile?.role === 'admin');
    onAdmissionSaved(welcome);
    onToast(`Admission form saved successfully — ${saved.full_name} has been added`);

    setForm(createAdmissionForm(students));
    setInfoRecords([]);
    setFormOpen(false);
    return true;
  };
  const submitAdmission = async (event: FormEvent) => { event.preventDefault(); await saveAdmission(form); };
  const addToSession = async () => { await saveAdmission({ ...form, data_source: 'current_session' }); };
  const pageDescription: Record<View, string> = { dashboard: 'Your school overview for a happy, organized day.', myattendance: 'Check in and check out, with your location recorded.', users: 'Create, suspend, or remove user accounts.', settings: 'Write the notices, reminders and warnings every screen sends, in English and Urdu.', students: 'Find a student, check their details, or open their record.', admission: 'Add a new learner to your school roster in a few simple steps.', sections: 'Browse class groups and see who is learning together.', attendance: 'Mark today’s attendance and keep your register up to date.', halfday: 'Issue a half-day gate pass when a student leaves school early. Attendance is updated and the parent is notified automatically.', homework: 'Set homework for a class, publish it, and keep the daily diary parents read.', liveclasses: 'Run an online audio or video class after school. An administrator approves each class, and student attendance is recorded automatically when a student joins the room.', gallery: 'Share a photo or video of a student or a whole class. An administrator approves each item before it appears in the family’s gallery.', sms: 'Send a kind, timely WhatsApp note to guardians of absent students.', promotions: 'Review each student’s next class, record the final term result, and promote with a saved condition where needed.', fees: 'Collect fees, generate challans, follow up on dues and review collection reports.', staff: 'Add and manage the logins for your teachers, office assistants and accountants.', exams: 'Set up examinations and their subjects, enter marks, and review results and report cards.', finance: 'Record expenses and other income, then review the ledger, trial balance, income statement and reports.', utility: 'Visiting cards, job applications, events, announcements, timetables and holidays — everyday school tools in one place.', setup: 'Manage classes, sessions, the school profile, defaults and grading system.', withdrawals: 'Keep your roster tidy when a student leaves the school.', certificates: 'Issue a certificate for a student, then approve it to release it to the family portals.', approvals: 'Every decision the school is waiting on, in one place — approve or decline and the module behind it is updated straight away.', audit: 'The school’s own activity trail, and a one-click copy of everything the school keeps.', other: 'Helpful school details and everyday administration tools.', reports: 'See clear summaries for attendance and student records.', parentinbox: 'Messages from parents to the Principal.', syllabus: 'Track syllabus completion across all classes and subjects.', booklist: 'The prescribed books for each class and subject, plus the summer and winter school uniform guide.', ptm: 'Schedule parent-teacher meetings, record attendance and print summaries.', behavior: 'Record student behavior, appreciation, and complaints with parent portal visibility control.', staffmeetings: 'Schedule staff meetings, record minutes, track attendance and assign follow-up tasks to teachers.', papers: 'Generate question papers with the School Assistant, keep them in the confidential vault, seal them for the Principal and print watermarked copies.', teacherdiary: 'Teachers log each period\u2019s lesson; the office verifies students\u2019 copies and awards praise stars, warnings or fines.' };
  const [accent, setAccentState] = useState<AccentId>(() => {
    const saved = window.localStorage.getItem('schooldesk_accent');
    return saved === 'olive' || saved === 'navy' || saved === 'emerald' ? saved : 'teal';
  });
  const [accentTheme, setAccentTheme] = useState<ThemeId>(() => {
    const attr = document.documentElement.getAttribute('data-theme');
    return attr === 'dark' || attr === 'espresso' ? attr : 'light';
  });
  useEffect(() => {
    // Appearance lives on the document root, so the card reads and writes the same
    // attributes the shell manages and stays in step with the top-bar theme toggle.
    const observer = new MutationObserver(() => {
      const attr = document.documentElement.getAttribute('data-theme');
      setAccentTheme(attr === 'dark' || attr === 'espresso' ? attr : 'light');
      const saved = window.localStorage.getItem('schooldesk_accent');
      setAccentState(saved === 'olive' || saved === 'navy' || saved === 'emerald' ? saved : 'teal');
    });
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme', 'data-accent'] });
    return () => observer.disconnect();
  }, []);
  const setAccent = (next: AccentId) => {
    setAccentState(next);
    window.localStorage.setItem('schooldesk_accent', next);
    document.documentElement.setAttribute('data-accent', next);
  };
  // The saved student behind the admission form when it is open on the Search Student
  // screen. Counter roles may create a brand-new admission but never amend a saved one.
  const admissionRecordStudent = view === 'students' ? students.find((student) => student.full_name === form.full_name && student.admission_number === form.admission_number) ?? null : null;
  return <div className="page module-page"><div className="module-heading"><div><span className="eyebrow">School workspace</span><h1>{title}</h1><p>{pageDescription[view]}</p></div>{view === 'students' && <button className="primary-button" onClick={() => setFormOpen(true)}><Plus size={18} /> New admission</button>}</div>
    {view === 'settings' && <AppearanceCard theme={accentTheme} onThemeChange={setTheme} accent={accent} onAccentChange={setAccent} />}
    {view === 'settings' && (profile?.role === 'admin' || isOfficeAssistantRole(profile?.role)) && <SchoolLetterheadCard onToast={onToast} />}
    {view === 'admission' || (view === 'students' && formOpen) ? <AdmissionForm form={form} setForm={setForm} infoRecords={infoRecords} onSaveInfo={saveInfoRecord} onDeleteInfo={deleteInfoRecord} onClear={clearAdmission} onSubmit={submitAdmission} onAddToSession={addToSession} onCancel={() => setFormOpen(false)} onToast={onToast} siblingContext={siblingContext} familyLedger={familyLedger} familyStatementInfo={familyStatementInfo} recordStudent={admissionRecordStudent} readOnly={Boolean(admissionRecordStudent) && isCounterRole(profile?.role)} onAutoGenerate={() => { void (async () => { const number = await fetchNextAdmissionNumber(); setForm({ ...form, admission_number: number }); onToast(`Admission number ${number} generated`); })(); }} onPrintBlank={() => setBlankFormOpen(true)} /> : null}
    {blankFormOpen && <BlankAdmissionSheet institution={institution} onClose={() => setBlankFormOpen(false)} />}
    {view === 'withdrawals' ? <WithdrawStudentsPanel students={students} onToast={onToast} onRefresh={onRefresh} /> : view === 'settings' ? <NoticeTemplateSettings onToast={onToast} /> : view === 'students' ? <StudentSearch students={students} loading={loading} loadError={loadError} onToast={onToast} onRefresh={onRefresh} onCreatedLogin={onCreatedLogin} onSendNotice={onSendNotice} /> : view === 'attendance' ? <AttendanceManager students={students} onToast={onToast} onSendNotice={onSendNotice} /> : view === 'halfday' ? <HalfDayGatePass students={students} onToast={onToast} canApprove={canApproveGatePass} readOnly={isTeacher} /> : view === 'homework' ? <HomeworkModule students={students} onToast={onToast} /> : view === 'sections' ? <SectionManager students={students} onToast={onToast} onRefresh={onRefresh} /> : view === 'reports' ? <Reports students={students} attendance={attendance} /> : view === 'sms' ? <AbsenteeAlertsPanel onToast={onToast} onQueueChanged={onAlertsChanged} /> : view === 'promotions' ? <PromoteStudentsPanel students={students} onToast={onToast} onRefresh={onRefresh} /> : view === 'fees' ? <FeeManagementPanel students={students} onToast={onToast} onRefresh={onRefresh} onSendNotice={onSendNotice} /> : view === 'other' ? <OtherInformation onToast={onToast} /> : <div className="panel roster-panel">{loading ? <div className="empty-state large">Loading students…</div> : loadError ? <div className="empty-state large">{loadError}</div> : <><div className="table-toolbar"><div className="search-field"><Search size={18} /><input value={searchTerm} onChange={(event) => setSearchTerm(event.target.value)} placeholder="Search by name, admission number or class" /></div><span className="result-count">{filteredStudents.length} students</span></div><StudentTable students={filteredStudents} /></>}</div>}
  </div>;
}


function StudentTable({ students }: { students: Student[] }) { return <div className="table-wrap"><table><thead><tr><th>Student</th><th>Admission no.</th><th>Class</th><th>Father / Guardian</th><th>Roll no.</th><th>Status</th><th /></tr></thead><tbody>{students.map((student, index) => <tr key={student.id}><td><div className="table-student"><div className={`student-avatar avatar-${index % 4}`}>{student.full_name.split(' ').map((word) => word[0]).join('').slice(0, 2)}</div><strong>{student.full_name}</strong></div></td><td className="muted-cell">{student.admission_number}</td><td>{student.class_name} · {student.section_name}</td><td><span>{student.fathers_name || student.guardian_name}</span><small>{student.guardian_phone}</small></td><td className="muted-cell">{student.roll_number || '—'}</td><td><span className="status-pill">{student.status === 'promoted' ? 'Pass Out' : student.status === 'withdrawn' ? 'Inactive' : 'Active'}</span></td><td><button className="row-more"><MoreHorizontal size={18} /></button></td></tr>)}</tbody></table>{students.length === 0 && <div className="empty-state large">No students match these filters. Try clearing one or two fields.</div>}</div>; }
function Reports({ students, attendance }: { students: Student[]; attendance: Attendance[] }) {
  const { profile } = useAuth();
  // The office counter reads the reports on screen and may print them, but nothing leaves
  // the page as a file and every view of it carries their own name.
  const readOnly = isOfficeAssistantRole(profile?.role);
  const present = attendance.filter((item) => item.status === 'present').length;
  const [idCardsOpen, setIdCardsOpen] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const onToast = (message: string) => { setToast(message); window.setTimeout(() => setToast(null), 3200); };
  const body = <div className="page module-page"><div className="report-doc-header"><SchoolLogo alt="SchoolDesk" /><div><strong>SchoolDesk</strong><span>Official school report</span></div></div><div className="report-grid"><div className="report-card report-highlight"><span className="eyebrow light">Attendance report</span><h2>A healthy rhythm, day by day.</h2><p>Your school is building a strong attendance habit this term.</p><div className="report-number">{attendance.length ? Math.round((present / attendance.length) * 100) : 0}<small>% overall</small></div></div><div className="report-card"><span className="eyebrow">Student records</span><h2>Enrolment at a glance</h2><div className="bar-stat"><span><b>{students.filter((student) => student.gender === 'Girl').length}</b> Girls</span><i><em style={{ width: `${students.length ? students.filter((student) => student.gender === 'Girl').length / students.length * 100 : 0}%` }} /></i></div><div className="bar-stat"><span><b>{students.filter((student) => student.gender === 'Boy').length}</b> Boys</span><i><em className="coral-bar" style={{ width: `${students.length ? students.filter((student) => student.gender === 'Boy').length / students.length * 100 : 0}%` }} /></i></div><div className="report-foot">{students.length} active students across the school</div></div><div className="report-card report-card-action"><div className="report-card-icon"><CreditCard size={20} /></div><div className="report-card-copy"><strong>Student ID cards</strong><span>Print CR80 cards — 85.6 mm × 54 mm — in horizontal or vertical designs, front and back.</span><button type="button" className="secondary-button" onClick={() => setIdCardsOpen(true)}><CreditCard size={15} /> Open ID card generator</button></div></div></div>{idCardsOpen && <StudentIdCardGenerator students={students} onClose={() => setIdCardsOpen(false)} onToast={onToast} />}<FeeRecoveryAuditPanel students={students} onToast={onToast} canExport={!readOnly} /><StudentReportsTab onToast={onToast} canExport={!readOnly} canPrint={!readOnly} />{toast && <div className="toast"><Check size={17} /> {toast}</div>}</div>;
  if (!readOnly) return body;
  return <ReadOnlyGuard name={profile?.full_name ?? 'School staff'} role={designationFor(profile?.role)}>{body}</ReadOnlyGuard>;
}

export default App;
