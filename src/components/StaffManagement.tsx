import { useCallback, useEffect, useState, type ComponentType } from 'react';
import { Ban, BookOpen, Briefcase, Cake, Calculator, CalendarCheck, CalendarDays, Check, CreditCard, FileBadge, GraduationCap, KeyRound, Landmark, Loader as Loader2, Pencil, Phone, PiggyBank, ScrollText, Search, Shield, Trash2, Upload, UserCog, UserPlus, Users, Wallet, X } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { useAuth, type UserProfile, type UserRole } from '@/lib/auth';
import { isCounterRole, canScanStaffAttendanceRole } from '@/lib/access';
import { setStaffBirthday } from '@/lib/birthdays';
import {
  isStaffActive,
  matchesStaffSearch,
  STAFF_SCOPES,
  STAFF_STATUSES,
  STAFF_STATUS_HINTS,
  STAFF_STATUS_LABELS,
  STAFF_STATUS_TONES,
  staffId,
  type StaffScope,
  type StaffStatus,
} from '@/lib/staffDirectory';
import { ResetPasswordModal, ResetUsernameModal } from '@/components/AdminPanel';
import { StaffFormModal } from '@/components/StaffFormModal';
import { StaffCredentialsModal } from '@/components/StaffCredentialsModal';
import { STAFF_ROLE_OPTIONS, STAFF_MEMBER_COLUMNS, type SavedStaffMember, type StaffMemberRecord } from '@/lib/staffProfile';
import { CsvImportModal, type CsvImportConfig } from '@/components/CsvImportModal';
import { generatePassword, provisionPortalAccount } from '@/lib/portalAccounts';
import { logAuditEvent } from '@/lib/auditLog';

const staffCsvConfig: CsvImportConfig = {
  title: 'Import staff from CSV',
  columns: [
    { key: 'full_name', label: 'Full Name', required: true },
    { key: 'role', label: 'Role', required: true },
    { key: 'mobile_number', label: 'Mobile Number', required: true },
    { key: 'username', label: 'Username', required: true },
    { key: 'father_name', label: "Father's Name" },
    { key: 'gender', label: 'Gender' },
    { key: 'date_of_birth', label: 'Date of Birth' },
    { key: 'cnic', label: 'CNIC' },
    { key: 'qualification', label: 'Qualification' },
    { key: 'joining_date', label: 'Joining Date' },
    { key: 'home_address', label: 'Home Address' },
  ],
  sampleRows: [
    ['Ayesha Siddiqui', 'teacher', '03001234567', '03001234567', 'Abdul Siddiqui', 'female', '1990-04-12', '35202-1234567-2', 'M.A Education', '2024-01-15', 'House 5, Street 10, Lahore'],
  ],
  templateFilename: 'schooldesk-staff-template.csv',
  rowToPayload: (row) => ({
    full_name: row.full_name,
    role: row.role,
    mobile_number: row.mobile_number,
    username: row.username,
    password: generatePassword(),
    father_name: row.father_name || '',
    gender: row.gender || '',
    date_of_birth: row.date_of_birth || '',
    cnic: row.cnic || '',
    qualification: row.qualification || '',
    joining_date: row.joining_date || '',
    home_address: row.home_address || '',
  }),
  insertOne: async (payload) => {
    const role = (payload.role as UserRole) ?? 'teacher';
    if (!STAFF_ROLE_OPTIONS.some((option) => option.value === role)) {
      return { error: `Unknown role "${String(payload.role ?? '')}". Use one of ${STAFF_ROLE_OPTIONS.map((option) => option.value).join(', ')}.` };
    }
    const username = String(payload.username ?? '');
    const password = String(payload.password ?? '');
    const fullName = String(payload.full_name ?? '');
    const mobile = payload.mobile_number ? String(payload.mobile_number) : null;
    const { error } = await provisionPortalAccount({
      username,
      password,
      fullName,
      role,
      mobile,
    });
    if (error) return { error };
    await logAuditEvent({
      action: 'account_created',
      category: 'accounts',
      entityType: 'user_account',
      entityLabel: `${fullName} · ${role}`,
      details: { username, role, imported: true },
    });
    return { error: null };
  },
};
import { StaffAttendanceTab } from '@/components/StaffAttendanceTab';
import { PayPackagesTab } from '@/components/PayPackagesTab';
import { AdvancesAndPfTab } from '@/components/AdvancesAndPfTab';
import { PaySalaryTab } from '@/components/PaySalaryTab';
import { StaffCnicCell } from '@/components/StaffCnicCell';
import { PersonAvatar } from '@/components/PersonAvatar';
import { StaffLeaveTab } from '@/components/StaffLeaveTab';
import { ClassSubjectsTab } from '@/components/StaffStarterTabs';
import { IssueCertificateTab } from '@/components/IssueCertificateTab';
import { StaffReportsTab } from '@/components/StaffReportsTab';
import { StaffIdCardGenerator } from '@/components/StaffIdCardGenerator';

const ROLE_LABELS: Record<UserRole, string> = {
  admin: 'Administrator',
  teacher: 'Teacher',
  parent: 'Parent',
  office_assistant: 'Office Assistant',
  accountant: 'Accountant',
  support_staff: 'Support Staff',
  student: 'Student',
  student_parent: 'Student / Parent',
};

// Only roles that belong to the school's own workforce appear on this screen.
// Parents and students are managed through their own records.
const STAFF_ROLES: UserRole[] = ['teacher', 'office_assistant', 'accountant', 'support_staff', 'admin'];

// Staff birthdays, CNIC and mobile number are recorded here so the daily birthday check
// can wish them and the office has the identity number to hand. The full personnel
// record is read by the add / edit form.
type StaffRow = StaffMemberRecord;

// Every section of staff management is its own entry in the tab bar, so a section can be
// opened without first opening the one it used to be grouped under.
type StaffTabKey =
  | 'directory' | 'attendance' | 'classes' | 'leave' | 'packages'
  | 'advances' | 'pf' | 'salary' | 'history' | 'certificate' | 'reports' | 'idcards';

const STAFF_TABS: { key: StaffTabKey; label: string; icon: ComponentType<{ size?: number | string; className?: string }> }[] = [
  { key: 'directory', label: 'Staff directory', icon: Users },
  { key: 'attendance', label: 'Daily attendance', icon: CalendarCheck },
  { key: 'classes', label: 'Class & subjects', icon: BookOpen },
  { key: 'leave', label: 'Leave management', icon: CalendarDays },
  { key: 'packages', label: 'Pay packages', icon: Wallet },
  { key: 'advances', label: 'Salary advances', icon: Landmark },
  { key: 'pf', label: 'Provident fund', icon: PiggyBank },
  { key: 'salary', label: 'Pay salary', icon: Calculator },
  { key: 'history', label: 'Paid history', icon: ScrollText },
  { key: 'certificate', label: 'Issue certificate', icon: FileBadge },
  { key: 'reports', label: 'Reports', icon: Briefcase },
  { key: 'idcards', label: 'Staff ID cards', icon: CreditCard },
];

// The counter roles keep the staff directory but take no part in payroll, and staff
// certificates are issued from the office, so those tabs are dropped from their menu.
const PAYROLL_HIDDEN_STAFF_TABS: StaffTabKey[] = ['packages', 'salary', 'history', 'certificate'];

export function StaffManagement({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const isPayrollRestricted = isCounterRole(profile?.role);
  const [users, setUsers] = useState<StaffRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [search, setSearch] = useState('');
  const [roleFilter, setRoleFilter] = useState<'all' | UserRole>('all');
  const [scope, setScope] = useState<StaffScope>('active');
  const [showCreate, setShowCreate] = useState(false);
  const [tab, setTab] = useState<StaffTabKey>('directory');
  const [resetTarget, setResetTarget] = useState<UserProfile | null>(null);
  const [usernameTarget, setUsernameTarget] = useState<UserProfile | null>(null);
  const [statusTarget, setStatusTarget] = useState<StaffRow | null>(null);
  const [editTarget, setEditTarget] = useState<StaffRow | null>(null);
  const [credentials, setCredentials] = useState<{ member: SavedStaffMember; password: string; phone: string | null } | null>(null);
  const [importOpen, setImportOpen] = useState(false);

  const loadStaff = useCallback(async () => {
    setLoading(true);
    try {
      const { data, error } = await supabase
        .from('user_profiles')
        .select(STAFF_MEMBER_COLUMNS)
        .in('role', STAFF_ROLES)
        .order('full_name');
      if (!error && data) setUsers((Array.isArray(data) ? data : []) as unknown as StaffRow[]);
    } catch {
      setUsers([]);
    }
    setLoading(false);
  }, []);

  useEffect(() => { void loadStaff(); }, [loadStaff]);

  // A status change can move someone between the two sub-tabs, so the row is patched in
  // place rather than removed from the list the way a deletion is.
  const setStatusLocally = (userId: string, status: StaffStatus) => {
    setUsers((prev) => (Array.isArray(prev) ? prev : []).map((row) => (row?.id === userId ? { ...row, status } : row)));
  };

  const safeUsers = Array.isArray(users) ? users : [];
  const filtered = safeUsers.filter((user) => {
    if (!user) return false;
    if (roleFilter !== 'all' && user.role !== roleFilter) return false;
    if (scope !== 'all' && isStaffActive(user.status) !== (scope === 'active')) return false;
    return matchesStaffSearch(user, search, (role) => ROLE_LABELS[role]);
  });

  const toggleSuspend = async (user: UserProfile) => {
    const newStatus = user.status === 'active' ? 'suspended' : 'active';
    const { error } = await supabase.rpc('admin_set_account_status', { p_user_id: user.id, p_status: newStatus });
    if (error) {
      onToast(
        error.message === 'You cannot suspend your own account'
          ? 'You cannot suspend your own account.'
          : error.message === 'The last administrator account cannot be suspended'
            ? 'The last administrator account cannot be suspended.'
            : 'Could not update account status.',
      );
      return;
    }
    setStatusLocally(user.id, newStatus);
    onToast(`${user.full_name} has been ${newStatus === 'suspended' ? 'suspended' : 'reactivated'}.`);
  };

  const removeStaff = async (user: UserProfile) => {
    const { error } = await supabase.rpc('admin_remove_user', { p_user_id: user.id });
    if (error) { onToast(error.message || 'Could not remove this account.'); return; }
    setUsers((prev) => (Array.isArray(prev) ? prev : []).filter((u) => u?.id !== user.id));
    onToast(`${user.full_name}'s account was removed.`);
  };

  const countOf = (role: UserRole) => safeUsers.filter((user) => user?.role === role).length;

  const activeCount = safeUsers.filter((user) => isStaffActive(user?.status)).length;
  const inactiveCount = safeUsers.length - activeCount;

  const saveBirthday = async (user: StaffRow, value: string) => {
    const next = value || null;
    setUsers((prev) => (Array.isArray(prev) ? prev : []).map((row) => (row?.id === user.id ? { ...row, date_of_birth: next } : row)));
    const { error } = await setStaffBirthday(user.id, next);
    if (error) { onToast(error); void loadStaff(); return; }
    onToast(next ? `${user.full_name}'s date of birth was saved.` : `${user.full_name}'s date of birth was cleared.`);
  };

  return (
    <div className="admin-panel">
      <div className="admin-header">
        <div>
          <span className="eyebrow">Administration</span>
          <h2>Staff management</h2>
          <p>Create and manage the logins for your teachers, office assistants and accountants. Teachers sign in with their mobile number.</p>
        </div>
        <div className="admin-header-actions">
          {!isPayrollRestricted && (
            <button className="secondary-button" onClick={() => setImportOpen(true)}>
              <Upload size={17} /> Import CSV
            </button>
          )}
          {!isPayrollRestricted && (
            <button className="primary-button" onClick={() => setShowCreate(true)}>
              <UserPlus size={17} /> Add staff member
            </button>
          )}
        </div>
      </div>

      <div className="staff-tabs" role="tablist">
        {STAFF_TABS.filter((entry) => !isPayrollRestricted || !PAYROLL_HIDDEN_STAFF_TABS.includes(entry.key)).map(({ key, label, icon: Icon }) => (
          <button
            key={key}
            type="button"
            role="tab"
            aria-selected={tab === key}
            className={`att-tab ${tab === key ? 'active' : ''}`}
            onClick={() => setTab(key)}
          >
            <Icon size={15} /> {label}
          </button>
        ))}
      </div>

      {tab === 'attendance' ? (
        <StaffAttendanceTab onToast={onToast} staff={safeUsers} viewOnly={!canScanStaffAttendanceRole(profile?.role)} />
      ) : tab === 'classes' ? (
        <ClassSubjectsTab />
      ) : tab === 'leave' ? (
        <StaffLeaveTab onToast={onToast} staff={safeUsers} />
      ) : tab === 'packages' ? (
        <PayPackagesTab staff={safeUsers} onToast={onToast} />
      ) : tab === 'advances' ? (
        <AdvancesAndPfTab staff={safeUsers} onToast={onToast} initialView="advances" />
      ) : tab === 'pf' ? (
        <AdvancesAndPfTab staff={safeUsers} onToast={onToast} initialView="pf" />
      ) : tab === 'salary' ? (
        <PaySalaryTab staff={safeUsers} onToast={onToast} initialView="pay" />
      ) : tab === 'history' ? (
        <PaySalaryTab staff={safeUsers} onToast={onToast} initialView="history" />
      ) : tab === 'certificate' ? (
        <IssueCertificateTab staff={safeUsers} onToast={onToast} />
      ) : tab === 'reports' ? (
        <StaffReportsTab staff={safeUsers} onToast={onToast} isPayrollRestricted={isPayrollRestricted} />
      ) : tab === 'idcards' ? (
        <StaffIdCardGenerator staff={safeUsers} onClose={() => setTab('directory')} onToast={onToast} />
      ) : (
        <>
      <div className="admin-stats">
        <div className="admin-stat"><Briefcase size={20} /><strong>{safeUsers.length}</strong><span>Total staff</span></div>
        <div className="admin-stat admin-stat-teacher"><GraduationCap size={20} /><strong>{countOf('teacher')}</strong><span>Teachers</span></div>
        <div className="admin-stat admin-stat-assistant"><Users size={20} /><strong>{countOf('office_assistant')}</strong><span>Office Assistants</span></div>
        <div className="admin-stat admin-stat-accountant"><Calculator size={20} /><strong>{countOf('accountant')}</strong><span>Accountants</span></div>
        <div className="admin-stat admin-stat-assistant"><Users size={20} /><strong>{countOf('support_staff')}</strong><span>Support Staff</span></div>
        <div className="admin-stat admin-stat-admin"><Shield size={20} /><strong>{countOf('admin')}</strong><span>Administrators</span></div>
        <div className="admin-stat admin-stat-suspended"><Ban size={20} /><strong>{safeUsers.filter((u) => !isStaffActive(u?.status)).length}</strong><span>Inactive</span></div>
      </div>

      <div className="panel roster-panel staff-directory">
        <div className="pending-bar staff-status-tabs">
          <div className="pending-tabs" role="tablist">
            {STAFF_SCOPES.map((option) => (
              <button
                key={option.value}
                type="button"
                role="tab"
                aria-selected={scope === option.value}
                className={`pending-tab ${scope === option.value ? 'active' : ''}`}
                title={option.hint}
                onClick={() => setScope(option.value)}
              >
                {option.label} staff
                <span className="pending-tab-count">
                  {option.value === 'active'
                    ? activeCount
                    : option.value === 'inactive'
                      ? inactiveCount
                      : safeUsers.length}
                </span>
              </button>
            ))}
          </div>
          <span className="staff-scope-hint">
            {STAFF_SCOPES.find((option) => option.value === scope)?.hint}
          </span>
        </div>

        <div className="table-toolbar">
          <div className="search-field">
            <Search size={18} />
            <input
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Search by name, ID, CNIC, phone, username or role"
            />
          </div>
          <div className="staff-directory-filters">
            <div className="segmented-control compact" role="group" aria-label="Show active, inactive or all staff">
              {STAFF_SCOPES.map((option) => (
                <button
                  key={option.value}
                  type="button"
                  className={scope === option.value ? 'selected' : ''}
                  onClick={() => setScope(option.value)}
                >
                  {option.label}
                </button>
              ))}
            </div>
            <select
              className="staff-role-filter"
              value={roleFilter}
              onChange={(e) => setRoleFilter(e.target.value as 'all' | UserRole)}
            >
              <option value="all">All roles</option>
              {STAFF_ROLES.map((role) => <option key={role} value={role}>{ROLE_LABELS[role]}</option>)}
            </select>
            <span className="result-count">{filtered.length} staff</span>
          </div>
        </div>
        <div className="table-wrap">
          <table>
            <thead>
              <tr><th>Name</th><th>Staff ID</th><th>Username</th><th>Phone</th><th>CNIC</th><th>Role</th><th>Birthday</th><th>Status</th><th /></tr>
            </thead>
            <tbody>
              {filtered.map((user) => (
                <tr key={user.id}>
                  <td>
                    <div className="table-student">
                      <PersonAvatar photoUrl={user.photo_url} name={user.full_name} />
                      <strong>{user.full_name}</strong>
                    </div>
                  </td>
                  <td className="muted-cell">{user.staff_code ?? staffId(user.id)}</td>
                  <td className="muted-cell">{user.username}</td>
                  <td className="muted-cell">
                    {user.mobile_number
                      ? <a className="staff-phone" href={`tel:${user.mobile_number}`}><Phone size={13} /> {user.mobile_number}</a>
                      : '—'}
                  </td>
                  <td>
                    <StaffCnicCell
                      userId={user.id}
                      value={user.cnic}
                      onSaved={(cnic) => setUsers((prev) => (Array.isArray(prev) ? prev : []).map((row) => (row?.id === user.id ? { ...row, cnic } : row)))}
                      onToast={onToast}
                    />
                  </td>
                  <td><span className={`role-badge role-${user.role}`}>{ROLE_LABELS[user.role]}</span></td>
                  <td>
                    <label className="birthday-cell" title="Used by the daily birthday check">
                      <Cake size={14} />
                      <input
                        type="date"
                        value={user.date_of_birth ?? ''}
                        onChange={(event) => void saveBirthday(user, event.target.value)}
                        aria-label={`Date of birth for ${user.full_name}`}
                      />
                    </label>
                  </td>
                  <td>
                    <span className={`status-pill ${STAFF_STATUS_TONES[user.status as StaffStatus] ?? ''}`}>
                      {STAFF_STATUS_LABELS[user.status as StaffStatus] ?? user.status}
                    </span>
                  </td>
                  <td>
                    <div className="row-actions">
                      {!isPayrollRestricted && user.id !== profile?.id && (
                        <>
                          <button className="row-action-btn" onClick={() => setEditTarget(user)} title="Edit this staff member">
                            <Pencil size={15} />
                          </button>
                          <button className="row-action-btn" onClick={() => setResetTarget(user)} title="Set a new password">
                            <KeyRound size={15} />
                          </button>
                          <button className="row-action-btn" onClick={() => setUsernameTarget(user)} title="Change the username">
                            <UserCog size={15} />
                          </button>
                          <button className="row-action-btn" onClick={() => setStatusTarget(user)} title="Change the staff status">
                            <Ban size={15} />
                          </button>
                          <button
                            className="row-action-btn"
                            onClick={() => void toggleSuspend(user)}
                            title={user.status === 'active' ? 'Suspend' : 'Reactivate'}
                          >
                            {user.status === 'active' ? <Ban size={15} /> : <Check size={15} />}
                          </button>
                          <button className="row-action-btn row-action-danger" onClick={() => void removeStaff(user)} title="Remove account">
                            <Trash2 size={15} />
                          </button>
                        </>
                      )}
                      {!isPayrollRestricted && user.id === profile?.id && (
                        <button className="row-action-btn" onClick={() => setEditTarget(user)} title="Edit your staff record">
                          <Pencil size={15} />
                        </button>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          {filtered.length === 0 && (
            <div className="empty-state large">
              {loading
                ? 'Loading staff…'
                : safeUsers.length === 0
                  ? 'No staff members yet. Add the first one with "Add staff member".'
                  : scope === 'inactive'
                    ? 'No inactive or former staff match these filters.'
                    : 'No staff members match your search.'}
            </div>
          )}
        </div>
      </div>
        </>
      )}

      {showCreate && (
        <StaffFormModal
          member={null}
          onClose={() => setShowCreate(false)}
          onSaved={(result) => {
            setShowCreate(false);
            void loadStaff();
            // Every staff role has a portal login, so the details are handed over straight
            // away in a window built for printing or sending them on WhatsApp.
            setCredentials({ member: result.saved, password: result.password, phone: result.phone });
          }}
          onToast={onToast}
        />
      )}
      {editTarget && (
        <StaffFormModal
          member={editTarget}
          onClose={() => setEditTarget(null)}
          onSaved={(result) => {
            setEditTarget(null);
            void loadStaff();
            if (result.saved.created) setCredentials({ member: result.saved, password: result.password, phone: result.phone });
            else onToast(`${result.saved.fullName}'s record was updated.`);
          }}
          onToast={onToast}
        />
      )}
      {credentials && (
        <StaffCredentialsModal
          member={credentials.member}
          password={credentials.password}
          phone={credentials.phone}
          onClose={() => setCredentials(null)}
          onToast={onToast}
        />
      )}
      {resetTarget && (
        <ResetPasswordModal user={resetTarget} onClose={() => setResetTarget(null)} onToast={onToast} />
      )}
      {importOpen && (
        <CsvImportModal config={staffCsvConfig} onClose={() => { setImportOpen(false); void loadStaff(); }} onToast={onToast} />
      )}
      {usernameTarget && (
        <ResetUsernameModal
          user={usernameTarget}
          onClose={() => setUsernameTarget(null)}
          onSaved={() => { setUsernameTarget(null); void loadStaff(); }}
          onToast={onToast}
        />
      )}
      {statusTarget && (
        <StaffStatusModal
          user={statusTarget}
          isSelf={statusTarget.id === profile?.id}
          onClose={() => setStatusTarget(null)}
          onChanged={(status) => { setStatusLocally(statusTarget.id, status); setStatusTarget(null); }}
          onToast={onToast}
        />
      )}
    </div>
  );
}

// Changing a staff member's status is a deliberate choice between four states, so it gets a
// small dialog rather than a button that silently cycles through them.
function StaffStatusModal({ user, isSelf, onClose, onChanged, onToast }: {
  user: StaffRow;
  isSelf: boolean;
  onClose: () => void;
  onChanged: (status: StaffStatus) => void;
  onToast: (message: string) => void;
}) {
  const [status, setStatus] = useState<StaffStatus>(user.status as StaffStatus);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  const submit = async () => {
    setError('');
    if (status === user.status) { onClose(); return; }
    setBusy(true);
    const { error: saveError } = await supabase.rpc('admin_set_account_status', {
      p_user_id: user.id,
      p_status: status,
    });
    setBusy(false);
    if (saveError) {
      setError(
        saveError.message === 'You cannot suspend your own account'
          ? 'You cannot change your own account status.'
          : saveError.message === 'The last administrator account cannot be suspended'
            ? 'The last administrator account must stay active.'
            : 'The status could not be saved.',
      );
      return;
    }
    onToast(`${user.full_name} is now marked ${STAFF_STATUS_LABELS[status].toLowerCase()}.`);
    onChanged(status);
  };

  return (
    <div className="notice-overlay" onClick={onClose}>
      <section className="notice-modal payroll-modal" onClick={(event) => event.stopPropagation()}>
        <div className="notice-preview-top">
          <span className="eyebrow"><Ban size={14} /> Staff status</span>
          <button className="close-button" onClick={onClose} aria-label="Close"><X size={18} /></button>
        </div>

        <h2 className="payroll-modal-title">{user.full_name}</h2>
        <p className="payroll-modal-sub">{staffId(user.id)} · {ROLE_LABELS[user.role]}</p>

        <div className="staff-status-options">
          {STAFF_STATUSES.map((option) => (
            <button
              key={option}
              type="button"
              className={`staff-status-option${status === option ? ' selected' : ''}`}
              onClick={() => setStatus(option)}
            >
              <strong>{STAFF_STATUS_LABELS[option]}</strong>
              <small>{STAFF_STATUS_HINTS[option]}</small>
            </button>
          ))}
        </div>

        {isSelf && (
          <p className="staff-tab-note">This is your own account, so it has to stay Active.</p>
        )}

        {error && <div className="auth-error"><span>{error}</span></div>}

        <div className="notice-preview-actions">
          <button type="button" className="secondary-button" onClick={onClose}>Cancel</button>
          <button type="button" className="primary-button" onClick={() => void submit()} disabled={busy || isSelf}>
            {busy ? <Loader2 size={16} className="auth-spinner" /> : <Check size={16} />} Save status
          </button>
        </div>
      </section>
    </div>
  );
}


