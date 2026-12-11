import { useEffect, useRef, useState } from 'react';
import { Camera, Save, Trash2, Users, GraduationCap } from 'lucide-react';
import {
  fetchPrincipalMessage,
  preparePrincipalPhoto,
  savePrincipalMessage,
  type PrincipalMessage,
} from '@/lib/principalMessage';

type Tab = 'student' | 'staff';

export function PrincipalMessageEditor({ onToast }: { onToast: (message: string) => void }) {
  const [message, setMessage] = useState<PrincipalMessage | null>(null);
  const [tab, setTab] = useState<Tab>('student');
  const [greeting, setGreeting] = useState('Dear Students & Parents,');
  const [body, setBody] = useState('');
  const [staffGreeting, setStaffGreeting] = useState('Dear Colleagues,');
  const [staffBody, setStaffBody] = useState('');
  const [name, setName] = useState('Principal');
  const [designation, setDesignation] = useState('Principal');
  const [photoUrl, setPhotoUrl] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [photoBusy, setPhotoBusy] = useState(false);
  const inputRef = useRef<HTMLInputElement>(null);

  useEffect(() => {
    void (async () => {
      const { message: msg } = await fetchPrincipalMessage();
      if (msg) {
        setMessage(msg);
        setGreeting(msg.greeting);
        setBody(msg.body);
        setStaffGreeting(msg.staff_greeting);
        setStaffBody(msg.staff_body);
        setName(msg.principal_name);
        setDesignation(msg.designation);
        setPhotoUrl(msg.photo_url);
      }
      setLoading(false);
    })();
  }, []);

  const handlePhoto = async (file: File | undefined) => {
    if (!file) return;
    setPhotoBusy(true);
    const result = await preparePrincipalPhoto(file);
    setPhotoBusy(false);
    if ('error' in result) { onToast(result.error); return; }
    setPhotoUrl(result.dataUrl);
  };

  const removePhoto = () => setPhotoUrl(null);

  const handleSave = async () => {
    if (!greeting.trim() || !body.trim() || !staffGreeting.trim() || !staffBody.trim() || !name.trim()) {
      onToast('Both greeting headings, both messages, and principal name are required.');
      return;
    }
    setSaving(true);
    const { error } = await savePrincipalMessage({
      greeting: greeting.trim(),
      body: body.trim(),
      staff_greeting: staffGreeting.trim(),
      staff_body: staffBody.trim(),
      principal_name: name.trim(),
      designation: designation.trim(),
      photo_url: photoUrl,
    });
    setSaving(false);
    if (error) { onToast(error); return; }
    onToast('Principal messages saved.');
  };

  if (loading) return null;

  const tabButton = (value: Tab, label: string, icon: React.ReactNode) => (
    <button
      type="button"
      className={tab === value ? 'primary-button' : 'secondary-button'}
      style={{ padding: '8px 14px', fontSize: '0.875rem', display: 'inline-flex', alignItems: 'center', gap: '6px' }}
      onClick={() => setTab(value)}
    >
      {icon} {label}
    </button>
  );

  return (
    <section className="panel" style={{ marginBottom: '20px' }}>
      <div className="panel-header">
        <div>
          <span className="eyebrow">Principal&apos;s Permanent Message</span>
          <h2>Principal&apos;s Desk card</h2>
          <p className="panel-subtitle">Edit two welcome messages — one for Students &amp; Parents, one for Staff. The principal photo, name and designation are shared across both cards automatically.</p>
        </div>
        <Save size={20} />
      </div>

      <div style={{ display: 'flex', flexDirection: 'column', gap: '14px', padding: '0 20px 20px' }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: '16px' }}>
          <div style={{ position: 'relative', flexShrink: 0 }}>
            {photoUrl ? (
              <img src={photoUrl} alt="Principal" style={{ width: '80px', height: '80px', borderRadius: '50%', objectFit: 'cover', border: '3px solid var(--border-color)' }} />
            ) : (
              <div style={{ width: '80px', height: '80px', borderRadius: '50%', background: 'var(--surface-2)', display: 'flex', alignItems: 'center', justifyContent: 'center', border: '3px solid var(--border-color)', color: 'var(--text-muted)', fontSize: '0.75rem' }}>No photo</div>
            )}
          </div>
          <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
            <button type="button" className="secondary-button" onClick={() => inputRef.current?.click()} disabled={photoBusy}>
              <Camera size={14} /> {photoBusy ? 'Processing…' : photoUrl ? 'Change photo' : 'Upload photo'}
            </button>
            {photoUrl && (
              <button type="button" className="profile-photo-btn remove" onClick={removePhoto} disabled={photoBusy}>
                <Trash2 size={13} /> Remove photo
              </button>
            )}
            <span style={{ fontSize: '0.75rem', color: 'var(--text-muted)' }}>Shared across both cards</span>
          </div>
          <input ref={inputRef} type="file" accept="image/*" hidden onChange={(e) => { void handlePhoto(e.target.files?.[0]); e.target.value = ''; }} />
        </div>

        <div style={{ display: 'flex', gap: '10px', borderBottom: '2px solid var(--border-color)', paddingBottom: '12px' }}>
          {tabButton('student', 'Student & Parent Message', <GraduationCap size={15} />)}
          {tabButton('staff', 'Staff Message', <Users size={15} />)}
        </div>

        {tab === 'student' ? (
          <>
            <label className="form-field">
              <span className="form-label">Student &amp; Parent greeting heading</span>
              <input type="text" value={greeting} onChange={(e) => setGreeting(e.target.value)} maxLength={80} />
            </label>
            <label className="form-field">
              <span className="form-label">Student &amp; Parent motivational message</span>
              <textarea value={body} onChange={(e) => setBody(e.target.value)} rows={5} maxLength={1000} />
            </label>
          </>
        ) : (
          <>
            <label className="form-field">
              <span className="form-label">Staff greeting heading</span>
              <input type="text" value={staffGreeting} onChange={(e) => setStaffGreeting(e.target.value)} maxLength={80} />
            </label>
            <label className="form-field">
              <span className="form-label">Staff motivational message</span>
              <textarea value={staffBody} onChange={(e) => setStaffBody(e.target.value)} rows={5} maxLength={1000} />
            </label>
          </>
        )}

        <div style={{ display: 'flex', gap: '14px', flexWrap: 'wrap' }}>
          <label className="form-field" style={{ flex: '1 1 200px' }}>
            <span className="form-label">Principal name</span>
            <input type="text" value={name} onChange={(e) => setName(e.target.value)} maxLength={60} />
          </label>
          <label className="form-field" style={{ flex: '1 1 200px' }}>
            <span className="form-label">Designation</span>
            <input type="text" value={designation} onChange={(e) => setDesignation(e.target.value)} maxLength={80} placeholder="e.g. Principal, Ujala Public School" />
          </label>
        </div>

        <div>
          <button type="button" className="primary-button" disabled={saving} onClick={handleSave}>
            <Save size={16} /> {saving ? 'Saving…' : 'Save messages'}
          </button>
        </div>
      </div>
    </section>
  );
}
