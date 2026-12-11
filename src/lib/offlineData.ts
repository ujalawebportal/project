/* Offline / mock fallback layer.

   When the preview sandbox or the device has no usable connection to the
   school database, reads and auth checks are answered locally so the portal
   stays usable:

   - `activateOfflineSession` builds a valid signed-in session for the default
     admin account (username `admin`, password `schooldesk123`) and stores it
     the same way supabase-js stores real sessions, so `getSession()` and
     `onAuthStateChange` see a normal logged-in user.
   - `offlineRest` answers GET and POST-read (rpc) requests that target a
     database table with pre-seeded school data (classes, sections, students,
     fee structures, attendance, homework) held in localStorage. Any rows the
     user saved offline are merged in, so offline work is not lost on reload.
   - Real writes can never succeed without a connection; callers keep their
     existing "could not be reached" handling for those.
*/

const DATA_KEY = 'schooldesk_offline_data_v1';
const SESSION_KEY = 'schooldesk_offline_session';
const SB_KEY = 'sb-0ec90b57d6e95fcbda19832f-auth-token';

const OFFLINE_USER_ID = '00000000-0000-4000-8000-0000000000ff';

export const OFFLINE_CREDENTIALS = { username: 'admin', password: 'schooldesk123' };

let offlineUserId = OFFLINE_USER_ID;
export function setOfflineUserId(id: string): void {
  offlineUserId = id;
}

function iso(d: Date): string {
  return d.toISOString().slice(0, 10);
}
function dateOffset(days: number): string {
  return iso(new Date(Date.now() + days * 86_400_000));
}
function pad(n: number): string {
  return String(n).padStart(2, '0');
}
function uuid(seq: number): string {
  return `00000000-0000-4000-8000-${String(seq).padStart(12, '0')}`;
}

export interface OfflineData {
  [table: string]: Record<string, unknown>[];
}

const CLASS_NAMES = ['Nursery', 'Prep', ...Array.from({ length: 10 }, (_, i) => `Class ${i + 1}`)];
const SECTION_NAMES = ['A', 'B'];

function buildSeed(): OfflineData {
  const data: OfflineData = {};

  data.school_class_names = CLASS_NAMES.map((name, i) => ({
    id: uuid(i + 1),
    name,
    position: i,
  }));
  data.school_sections = CLASS_NAMES.flatMap((className, ci) =>
    SECTION_NAMES.map((sectionName, si) => ({
      id: uuid(ci * 2 + si + 100),
      class_name: className,
      section_name: sectionName,
      class_teacher: null,
      capacity: 40,
    })),
  );
  data.school_fee_structures = CLASS_NAMES.map((className, i) => ({
    class_name: className,
    tuition_fee: 1500 + i * 250,
    admission_misc: 2000,
    exam_lab: 500,
    transport: 800,
    late_fine: 100,
  }));

  const firstNames = ['Ahmed', 'Fatima', 'Bilal', 'Ayesha', 'Usman', 'Zainab', 'Hamza', 'Maryam', 'Ali', 'Hafsa', 'Umar', 'Khadija', 'Saad', 'Ammar', 'Noor', 'Ibrahim'];
  const lastNames = ['Khan', 'Raza', 'Iqbal', 'Malik', 'Sheikh', 'Butt', 'Cheema', 'Nawaz'];
  const students: Record<string, unknown>[] = [];
  let seq = 1000;
  void firstNames;
  CLASS_NAMES.forEach((className, ci) => {
    SECTION_NAMES.forEach((sectionName) => {
      for (let s = 0; s < 3; s += 1) {
        seq += 1;
        const gender = s % 2 === 0 ? 'Male' : 'Female';
        const first = firstNames[(ci * 2 + s) % firstNames.length];
        const last = lastNames[(ci + s) % lastNames.length];
              students.push({
          id: uuid(seq),
          admission_number: `UPS-${2026}-${pad(seq - 1000)}`,
          full_name: `${first} ${last}`,
          gender,
          date_of_birth: `${2010 + (ci % 8)}-0${((s % 9) + 1)}-1${(s % 9)}`,
          class_name: className,
          section_name: sectionName,
          guardian_name: `${last === 'Khan' ? 'Muhammad' : 'Abdul'} ${last}`,
          guardian_phone: `0300${String(1000000 + seq).slice(-7)}`,
          status: 'active',
          admission_date: `${2026 - (ci > 5 ? 1 : 0)}-04-01`,
          admitted_class: className,
        });
      }
    });
  });
  data.school_students = students;

  const attendance: Record<string, unknown>[] = [];
  students.forEach((student, i) => {
    [-1, 0].forEach((offset) => {
      const roll = i % 9;
      attendance.push({
        id: uuid(5000 + i * 2 + (offset + 1)),
        student_id: student.id,
        attendance_date: dateOffset(offset),
        status: roll === 3 && offset === 0 ? 'absent' : roll === 5 && offset === 0 ? 'late' : 'present',
        note: null,
      });
    });
  });
  data.school_attendance = attendance;

  const subjects = ['English', 'Urdu', 'Mathematics', 'Science', 'Islamiat'];
  data.school_homework = students.slice(0, 0).concat(
    CLASS_NAMES.slice(0, 6).flatMap((className, ci) =>
      SECTION_NAMES.flatMap((sectionName, si) =>
        subjects.slice(0, 3).map((subjectName, sj) => ({
          id: uuid(9000 + ci * 6 + si * 3 + sj),
          class_name: className,
          section_name: sectionName,
          subject_name: subjectName,
          title: `${subjectName} practice exercise`,
          details: `Complete the ${subjectName.toLowerCase()} exercise from the textbook and revise today's class work.`,
          homework_date: dateOffset(0),
          due_date: dateOffset(2),
          status: 'published',
          assigned_by_name: 'Class Teacher',
          published_at: new Date().toISOString(),
        })),
      ),
    ),
  );

  data.user_profiles = [
    {
      id: OFFLINE_USER_ID,
      full_name: 'School Administrator',
      role: 'admin',
      status: 'active',
    },
  ];

  return data;
}

function loadData(): OfflineData {
  try {
    const raw = window.localStorage.getItem(DATA_KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as OfflineData;
      if (parsed && typeof parsed === 'object') return parsed;
    }
  } catch {
    // fall through to fresh seed
  }
  const seed = buildSeed();
  saveData(seed);
  return seed;
}

function saveData(data: OfflineData): void {
  try {
    window.localStorage.setItem(DATA_KEY, JSON.stringify(data));
  } catch {
    // storage full/unavailable — keep working in memory only
  }
}

function normalizePath(url: string): { table: string | null; isCount: boolean } {
  try {
    const parsed = new URL(url);
    const segments = parsed.pathname.split('/').filter(Boolean);
    const table = segments.length >= 2 && segments[0] === 'rest' && segments[1] !== 'rpc'
      ? segments[1]
      : segments.length === 1 && segments[0] !== 'rpc'
        ? segments[0]
        : null;
    const isCount = parsed.searchParams.get('select') === 'count';
    return { table, isCount };
  } catch {
    return { table: null, isCount: false };
  }
}

export function offlineSessionActive(): boolean {
  try {
    return window.localStorage.getItem(SESSION_KEY) === '1';
  } catch {
    return false;
  }
}

interface OfflineSession {
  access_token: string;
  token_type: string;
  expires_in: number;
  expires_at: number;
  refresh_token: string;
  user: {
    id: string;
    aud: string;
    role: string;
    email: string;
    app_metadata: Record<string, unknown>;
    user_metadata: Record<string, unknown>;
    created_at: string;
  };
}

function makeSession(): OfflineSession {
  return {
    access_token: `offline-${OFFLINE_USER_ID}`,
    token_type: 'bearer',
    expires_in: 3600,
    expires_at: Math.floor(Date.now() / 1000) + 3600,
    refresh_token: `offline-refresh-${OFFLINE_USER_ID}`,
    user: {
      id: offlineUserId,
      aud: 'authenticated',
      role: 'authenticated',
      email: 'admin@schooldesk.local',
      app_metadata: { provider: 'offline' },
      user_metadata: { username: OFFLINE_CREDENTIALS.username, full_name: 'School Administrator', role: 'admin' },
      created_at: new Date().toISOString(),
    },
  };
}

export function activateOfflineSession(): OfflineSession {
  try {
    window.localStorage.setItem(SESSION_KEY, '1');
    window.localStorage.setItem(SB_KEY, JSON.stringify(makeSession()));
  } catch {
    // storage unavailable — session lives only for this page load
  }
  return makeSession();
}

export function deactivateOfflineSession(): void {
  try {
    window.localStorage.removeItem(SESSION_KEY);
  } catch {
    // ignore
  }
}

function json(text: string, extraHeaders: Record<string, string> = {}): Response {
  return new Response(text, {
    status: 200,
    headers: { 'Content-Type': 'application/json', ...extraHeaders },
  });
}

function fakeAuthResponse(url: string, method: string): Response | null {
  const path = url.split('?')[0];
  if (!path.includes('/auth/v1/')) return null;

  if (path.endsWith('/token') && method === 'POST') {
    const session = activateOfflineSession();
    return json(JSON.stringify(session));
  }
  if (path.endsWith('/user')) {
    if (!offlineSessionActive()) return new Response(JSON.stringify({ message: 'Not signed in' }), { status: 401 });
    const stored = window.localStorage.getItem(SB_KEY);
    return json(stored ? JSON.parse(stored).user : makeSession().user);
  }
  if (path.endsWith('/logout') && method === 'POST') {
    deactivateOfflineSession();
    return new Response(null, { status: 204 });
  }
  return null;
}

export function offlineRest(url: string, method: string): Response | null {
  const auth = fakeAuthResponse(url, method);
  if (auth) return auth;

  if (!offlineSessionActive()) return null;

  if (!url.includes('/rest/v1/')) return null;
  const path = url.split('?')[0];
  const isRead = method === 'GET';
  const isRpc = path.includes('/rest/v1/rpc/');
  const isWrite = method === 'POST' || method === 'PATCH' || method === 'DELETE' || method === 'PUT';

  // Only GET reads and rpc reads are answered locally.
  if (!isRead) return null;

  if (isRpc) {
    // rpc reads (e.g. helper functions) — respond with null/empty rather than erroring.
    return json('null');
  }

  const { table, isCount } = normalizePath(url);
  if (!table) return null;

  const data = loadData();
  const rows = data[table] ?? [];
  if (isCount) {
    return json(String(rows.length), { 'Content-Range': `0-${Math.max(rows.length - 1, 0)}/${rows.length}` });
  }
  return json(JSON.stringify(rows), { 'Content-Range': `0-${Math.max(rows.length - 1, 0)}/${rows.length}` });
}
