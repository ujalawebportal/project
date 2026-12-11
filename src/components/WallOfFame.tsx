import { useEffect, useMemo, useState, type ChangeEvent } from 'react';
import { Award, GraduationCap, Loader as Loader2, Pencil, Upload, X } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { useAuth, type UserRole } from '@/lib/auth';
import { photoDataUrlFromFile } from '@/lib/photoImage';
import type { Student } from '@/lib/schoolTypes';

export type WallOfFameEntry = {
  slot: string;
  full_name: string;
  class_name: string;
  description: string;
  photo_url: string | null;
};

// The roles allowed to curate the showcase. Everyone else sees it read-only.
export const WALL_OF_FAME_EDIT_ROLES: UserRole[] = ['admin', 'office_assistant', 'accountant'];

const SLOTS = [
  { slot: 'junior', badge: 'Junior Section' },
  { slot: 'senior', badge: 'Senior Section' },
] as const;

type SlotKey = (typeof SLOTS)[number]['slot'];

type Draft = {
  slot: SlotKey;
  full_name: string;
  class_name: string;
  description: string;
  photo_url: string | null;
};

const EMPTY: Record<SlotKey, WallOfFameEntry | null> = { junior: null, senior: null };

// The Wall of Fame: two side-by-side star-student cards shown on every dashboard.
// Administrators, office assistants and accountants can edit both cards; teachers
// and the family portal always see it read-only.
export function WallOfFame({ onToast, canEdit = false }: { onToast?: (message: string) => void; canEdit?: boolean }) {
  const { profile } = useAuth();
  const [entries, setEntries] = useState<Record<SlotKey, WallOfFameEntry | null>>(EMPTY);
  const [loading, setLoading] = useState(true);
  const [editing, setEditing] = useState(false);

  const canEditNow = canEdit && WALL_OF_FAME_EDIT_ROLES.includes(profile?.role ?? 'teacher' as UserRole);

  const load = async () => {
    const { data, error } = await supabase.from('school_wall_of_fame').select('slot, full_name, class_name, description, photo_url');
    if (!error && data) {
      const map: Record<SlotKey, WallOfFameEntry | null> = { ...EMPTY };
      for (const row of data as WallOfFameEntry[]) {
        if (row.slot === 'junior' || row.slot === 'senior') map[row.slot] = row;
      }
      setEntries(map);
    }
    setLoading(false);
  };

  useEffect(() => { void load(); }, []);

  return (
    <section className="panel wall-of-fame">
      <div className="panel-header">
        <div>
          <span className="eyebrow"><Award size={14} /> Wall of Fame</span>
          <h2>Our shining stars</h2>
          <p className="panel-subtitle">Celebrating the best of the Junior and Senior Sections.</p>
        </div>
        {canEditNow && (
          <button className="secondary-button" onClick={() => setEditing(true)}>
            <Pencil size={15} /> Edit Wall of Fame
          </button>
        )}
      </div>

      <div className="wall-of-fame-grid">
        {SLOTS.map(({ slot, badge }) => {
          const entry = entries[slot];
          return (
            <article className="wall-of-fame-card" key={slot}>
              <div className="wall-of-fame-photo">
                {loading ? (
                  <Loader2 size={26} className="auth-spinner" />
                ) : entry?.photo_url ? (
                  <img src={entry.photo_url} alt={entry.full_name || 'Wall of Fame student'} />
                ) : (
                  <span className="wall-of-fame-photo-empty"><GraduationCap size={30} /></span>
                )}
              </div>
              <div className="wall-of-fame-body">
                <strong>{loading ? '…' : entry?.full_name || 'Awaiting this term\u2019s star'}</strong>
                {entry?.class_name && <span>{entry.class_name}</span>}
                {entry?.description && <p>{entry.description}</p>}
              </div>
              <span className="wall-of-fame-badge">{badge}</span>
            </article>
          );
        })}
      </div>

      {editing && (
        <WallOfFameEditor
          entries={entries}
          onClose={() => setEditing(false)}
          onSaved={() => { setEditing(false); void load(); }}
          onToast={onToast}
        />
      )}
    </section>
  );
}

function WallOfFameEditor({ entries, onClose, onSaved, onToast }: {
  entries: Record<SlotKey, WallOfFameEntry | null>;
  onClose: () => void;
  onSaved: () => void;
  onToast?: (message: string) => void;
}) {
  const [slot, setSlot] = useState<SlotKey>('junior');
  const [draft, setDraft] = useState<Draft>({
    slot: 'junior',
    full_name: entries.junior?.full_name ?? '',
    class_name: entries.junior?.class_name ?? '',
    description: entries.junior?.description ?? '',
    photo_url: entries.junior?.photo_url ?? null,
  });
  const [saving, setSaving] = useState(false);

  const pickSlot = (next: SlotKey) => {
    setSlot(next);
    const entry = entries[next];
    setDraft({
      slot: next,
      full_name: entry?.full_name ?? '',
      class_name: entry?.class_name ?? '',
      description: entry?.description ?? '',
      photo_url: entry?.photo_url ?? null,
    });
  };

  const pickPhoto = async (event: ChangeEvent<HTMLInputElement>) => {
    const file = event.target.files?.[0];
    event.target.value = '';
    if (!file) return;
    try {
      const encoded = await photoDataUrlFromFile(file, 480);
      setDraft((current) => ({ ...current, photo_url: encoded }));
    } catch {
      onToast?.('That picture could not be used. Please try another one.');
    }
  };

  const save = async () => {
    if (!draft.full_name.trim()) { onToast?.('Please enter the student\u2019s name.'); return; }
    setSaving(true);
    const { error } = await supabase.rpc('wall_of_fame_upsert', {
      p_slot: draft.slot,
      p_full_name: draft.full_name.trim(),
      p_class_name: draft.class_name.trim(),
      p_description: draft.description.trim(),
      p_photo_url: draft.photo_url,
    });
    setSaving(false);
    if (error) { onToast?.('The Wall of Fame could not be saved. Please try again.'); return; }
    onToast?.('Wall of Fame updated.');
    onSaved();
  };

  return (
    <div className="notice-overlay" onClick={onClose}>
      <section className="notice-modal wall-of-fame-editor" onClick={(e) => e.stopPropagation()}>
        <div className="notice-preview-top">
          <div>
            <span className="eyebrow"><Award size={14} /> Wall of Fame</span>
            <h2 className="send-notice-heading">Edit the showcase</h2>
          </div>
          <button className="close-button" onClick={onClose} aria-label="Close"><X size={18} /></button>
        </div>

        <div className="notice-modal-body wall-of-fame-editor-body">
          <WallOfFameStudentPicker onDraft={(next) => setDraft((current) => ({ ...current, ...next }))} onToast={(message) => onToast?.(message)} />

          <div className="wall-of-fame-slot-tabs">
            {SLOTS.map(({ slot: key, badge }) => (
              <button
                key={key}
                type="button"
                className={`secondary-button${slot === key ? ' primary-button' : ''}`}
                onClick={() => pickSlot(key)}
              >
                {badge}
              </button>
            ))}
          </div>

          <div className="wall-of-fame-editor-photo">
            {draft.photo_url
              ? <img src={draft.photo_url} alt="Selected student" />
              : <span><GraduationCap size={28} /></span>}
            <label className="secondary-button wall-of-fame-upload">
              <Upload size={15} /> {draft.photo_url ? 'Change photo' : 'Upload photo'}
              <input type="file" accept="image/*" onChange={(e) => void pickPhoto(e)} />
            </label>
          </div>

          <label className="form-field">
            <span className="form-label">Student name</span>
            <input
              type="text"
              value={draft.full_name}
              onChange={(e) => setDraft({ ...draft, full_name: e.target.value })}
              placeholder="e.g. Ahmed Khan"
            />
          </label>

          <label className="form-field">
            <span className="form-label">Class</span>
            <input
              type="text"
              value={draft.class_name}
              onChange={(e) => setDraft({ ...draft, class_name: e.target.value })}
              placeholder="e.g. Class 3-B"
            />
          </label>

          <label className="form-field">
            <span className="form-label">Description</span>
            <textarea
              value={draft.description}
              onChange={(e) => setDraft({ ...draft, description: e.target.value })}
              rows={3}
              maxLength={300}
              placeholder="e.g. Top position holder — Annual Prize Day 2026"
            />
          </label>

          <div className="notice-preview-actions">
            <button type="button" className="secondary-button" onClick={onClose}>Cancel</button>
            <button type="button" className="primary-button" disabled={saving} onClick={() => void save()}>
              {saving ? <Loader2 size={16} className="auth-spinner" /> : null} Save Wall of Fame
            </button>
          </div>
        </div>
      </section>
    </div>
  );
}

function WallOfFameStudentPicker({ onDraft, onToast }: { onDraft: (patch: Partial<Draft>) => void; onToast: (message: string) => void }) {
  const [students, setStudents] = useState<Student[] | null>(null);
  const [loadFailed, setLoadFailed] = useState(false);

  useEffect(() => {
    let alive = true;
    void (async () => {
      const { data, error } = await supabase
        .from('students')
        .select('id, full_name, class_name, photo_url')
        .order('full_name');
      if (!alive) return;
      if (error || !data) { setLoadFailed(true); setStudents([]); return; }
      setStudents(data as Student[]);
    })();
    return () => { alive = false; };
  }, []);

  const options = students ?? [];
  if (loadFailed || !students) return null;

  const pickStudent = (studentId: string) => {
    if (!studentId) return;
    const student = options.find((s) => s.id === studentId);
    if (!student) return;
    onDraft({
      full_name: student.full_name,
      class_name: student.class_name,
      photo_url: student.photo_url ?? null,
    });
    onToast(`${student.full_name} selected from the roster.`);
  };

  return (
    <label className="form-field">
      <span className="form-label">Pick from admitted students</span>
      <select
        value=""
        onChange={(e) => pickStudent(e.target.value)}
        disabled={!options.length}
      >
        <option value="">Choose a student to auto-fill details</option>
        {options.map((student) => (
          <option key={student.id} value={student.id}>{student.full_name} — {student.class_name}</option>
        ))}
      </select>
    </label>
  );
}
