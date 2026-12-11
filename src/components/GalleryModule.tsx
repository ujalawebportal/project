import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  Camera, CircleCheck as CheckCircle2, Image as ImageIcon, Images, Loader as Loader2,
  RefreshCw, Trash2, Upload, Video, X,
} from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { useAuth } from '@/lib/auth';
import { useClassOptions, useClassSections, useSectionsForClass, withCurrent } from '@/lib/classSections';
import { scopedClasses, scopedSections, useTeacherScope } from '@/lib/teacherScope';
import { MediaLightbox } from '@/components/MediaLightbox';
import {
  deleteGalleryMedia,
  fetchGalleryMedia,
  mediaTypeLabel,
  prepareMedia,
  reviewGalleryMedia,
  shareGalleryMedia,
  statusLabel,
  uploaderRoleLabel,
  type GalleryMedia,
  type GalleryMediaType,
} from '@/lib/galleryMedia';

type Toast = (message: string) => void;
type GalleryTab = 'share' | 'mine' | 'approvals';

type ClassStudent = { id: string; full_name: string; class_name: string; section_name: string };

type Draft = {
  targetMode: 'class' | 'student';
  className: string;
  sectionName: string;
  studentId: string;
  title: string;
  caption: string;
};

const emptyDraft = (className: string, sectionName: string): Draft => ({
  targetMode: 'class',
  className,
  sectionName,
  studentId: '',
  title: '',
  caption: '',
});

// The Parent Gallery. A teacher or the accountant shares a photo or video for a child or
// a whole class; the item waits as "Pending Admin Approval" until an administrator
// approves it, and only then does it appear in the family's gallery. An administrator
// also sees the approval queue here, with a live count of what is waiting.
export function GalleryModule({ onToast, onPendingChanged }: { onToast: Toast; onPendingChanged?: () => void }) {
  const { profile } = useAuth();
  const classes = useClassOptions();
  const { sectionsFor } = useClassSections();
  const isAdmin = profile?.role === 'admin';
  // A teacher shares media for their own classes and sections only.
  const { scope, isTeacher } = useTeacherScope();
  const scopedClassList = isTeacher ? scopedClasses(scope, classes) : classes;

  const [tab, setTab] = useState<GalleryTab>(isAdmin ? 'approvals' : 'share');
  const [items, setItems] = useState<GalleryMedia[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [viewing, setViewing] = useState<GalleryMedia | null>(null);

  const [draft, setDraft] = useState<Draft>(() => emptyDraft(classes[0] ?? '', sectionsFor(classes[0] ?? '')[0] ?? ''));
  // The sections on offer follow the chosen class, so media is always filed under a
  // section that class really has.
  const sections = useSectionsForClass(draft.className);
  const scopedSectionList = isTeacher ? scopedSections(scope, draft.className, sections) : sections;

  const pickClass = (value: string) => setDraft({ ...draft, className: value, sectionName: sectionsFor(value)[0] ?? '', studentId: '' });
  const [students, setStudents] = useState<ClassStudent[]>([]);
  const [media, setMedia] = useState<{ type: GalleryMediaType; url: string; fileName: string } | null>(null);
  const [preparing, setPreparing] = useState(false);
  const [saving, setSaving] = useState(false);
  const [formError, setFormError] = useState<string | null>(null);
  const galleryInput = useRef<HTMLInputElement>(null);
  const cameraInput = useRef<HTMLInputElement>(null);

  const load = useCallback(async () => {
    const result = await fetchGalleryMedia();
    setItems(result.items);
    setError(result.error);
    setLoading(false);
  }, []);

  useEffect(() => { void load(); }, [load]);

  // The roster for the chosen class and section, so a single child can be picked.
  useEffect(() => {
    if (!draft.className || !draft.sectionName) { setStudents([]); return; }
    let cancelled = false;
    void (async () => {
      const { data } = await supabase
        .from('school_students')
        .select('id, full_name, class_name, section_name')
        .eq('status', 'active')
        .eq('class_name', draft.className)
        .eq('section_name', draft.sectionName)
        .order('full_name');
      if (!cancelled) setStudents((data ?? []) as ClassStudent[]);
    })();
    return () => { cancelled = true; };
  }, [draft.className, draft.sectionName]);

  const pending = useMemo(() => items.filter((item) => item.status === 'pending'), [items]);
  const mine = useMemo(() => items.filter((item) => item.uploader_id === profile?.id), [items, profile]);

  const onFilePicked = async (file: File | null | undefined) => {
    if (!file) return;
    setFormError(null);
    setPreparing(true);
    const result = await prepareMedia(file);
    setPreparing(false);
    if (result.error) { setFormError(result.error); return; }
    setMedia({ type: result.mediaType, url: result.mediaUrl, fileName: file.name });
    if (!draft.title.trim()) {
      setDraft((current) => ({ ...current, title: file.name.replace(/\.[^.]+$/, '').slice(0, 120) }));
    }
  };

  const resetForm = () => {
    setMedia(null);
    setFormError(null);
    setDraft((current) => ({ ...current, studentId: '', title: '', caption: '' }));
    if (galleryInput.current) galleryInput.current.value = '';
    if (cameraInput.current) cameraInput.current.value = '';
  };

  const submit = async () => {
    if (!profile) return;
    if (!draft.className) { setFormError('Choose the class this is for.'); return; }
    if (!draft.sectionName) { setFormError('Choose the section this is for.'); return; }
    if (draft.targetMode === 'student' && !draft.studentId) { setFormError('Choose the student this is for.'); return; }
    if (draft.title.trim().length < 2) { setFormError('Write a short title, for example "Science fair".'); return; }
    if (!media) { setFormError('Choose a photo or video, or take one with the camera.'); return; }

    const student = draft.targetMode === 'student' ? students.find((s) => s.id === draft.studentId) ?? null : null;
    setSaving(true);
    const result = await shareGalleryMedia(
      {
        studentId: draft.targetMode === 'student' ? draft.studentId : null,
        studentName: student?.full_name ?? null,
        className: draft.className,
        sectionName: draft.sectionName,
      },
      { title: draft.title, caption: draft.caption, mediaType: media.type, mediaUrl: media.url, fileName: media.fileName },
      { id: profile.id, fullName: profile.full_name, role: profile.role },
    );
    setSaving(false);
    if (result.error) { setFormError(result.error); return; }

    onToast('Shared. It is now waiting for the administrator to approve it.');
    resetForm();
    setTab('mine');
    await load();
    onPendingChanged?.();
  };

  const decide = async (item: GalleryMedia, decision: 'approved' | 'rejected') => {
    setBusyId(item.id);
    const result = await reviewGalleryMedia(item.id, decision);
    setBusyId(null);
    if (result.error) { onToast(result.error); return; }
    if (decision === 'approved') {
      onToast(`Published. ${result.parentNotices} parent notice${result.parentNotices === 1 ? '' : 's'} sent.`);
    } else {
      onToast('Rejected. The item was removed and will never reach the parent portal.');
    }
    if (viewing?.id === item.id) setViewing(null);
    await load();
    onPendingChanged?.();
  };

  const remove = async (item: GalleryMedia) => {
    setBusyId(item.id);
    const result = await deleteGalleryMedia(item.id);
    setBusyId(null);
    if (result.error) { onToast(result.error); return; }
    onToast('The item was removed.');
    if (viewing?.id === item.id) setViewing(null);
    await load();
    onPendingChanged?.();
  };

  const tabs: { id: GalleryTab; label: string; hint: string; icon: typeof Images }[] = [
    { id: 'share', label: 'Share Media', hint: 'Upload a photo or video', icon: Upload },
    { id: 'mine', label: 'My Uploads', hint: 'Track approval status', icon: Images },
    ...(isAdmin ? [{ id: 'approvals' as GalleryTab, label: 'Media Approvals', hint: 'Approve or reject', icon: CheckCircle2 }] : []),
  ];

  const statusClass = (status: string) => `gallery-status ${status}`;

  return (
    <div className="admin-panel gallery-module">
      <div className="admin-header">
        <div>
          <span className="eyebrow">Parent gallery</span>
          <h2>Student Photo &amp; Video Sharing</h2>
          <p>
            {isAdmin
              ? 'Review every photo and video your teachers and accountant share, then approve it to publish it to the family, or reject it to remove it. Nothing reaches a parent until you approve it.'
              : 'Share a photo or video of a student, or of a whole class. An administrator approves it before it appears in the family’s gallery.'}
          </p>
        </div>
        <button type="button" className="secondary-button" onClick={() => void load()} disabled={loading}>
          <RefreshCw size={15} /> Refresh
        </button>
      </div>

      <div className="att-tabs" role="tablist">
        {tabs.map((item) => {
          const Icon = item.icon;
          return (
            <button
              key={item.id}
              type="button"
              role="tab"
              aria-selected={tab === item.id}
              className={`att-tab ${tab === item.id ? 'active' : ''}`}
              onClick={() => setTab(item.id)}
            >
              <Icon size={15} />
              <span className="att-tab-label">
                {item.label}
                <small>{item.hint}</small>
              </span>
              {item.id === 'approvals' && pending.length > 0 && <span className="live-tab-count">{pending.length}</span>}
              {item.id === 'mine' && mine.filter((m) => m.status === 'pending').length > 0 && (
                <span className="live-tab-count">{mine.filter((m) => m.status === 'pending').length}</span>
              )}
            </button>
          );
        })}
      </div>

      {error && <p className="dmc-warning">{error}</p>}

      {tab === 'share' && (
        <section className="gallery-share-panel">
          <div className="gallery-share-grid">
            <div className="gallery-field-set">
              <label className="control-field">
                <span>Who is this for?</span>
                <select value={draft.targetMode} onChange={(event) => setDraft({ ...draft, targetMode: event.target.value as Draft['targetMode'], studentId: '' })}>
                  <option value="class">Entire class</option>
                  <option value="student">One student</option>
                </select>
              </label>
              <label className="control-field">
                <span>Class</span>
                <select value={draft.className} onChange={(event) => pickClass(event.target.value)}>
                  <option value="">Choose a class</option>
                  {withCurrent(scopedClassList, draft.className).map((name) => <option key={name} value={name}>{name}</option>)}
                </select>
              </label>
              <label className="control-field">
                <span>Section</span>
                <select value={draft.sectionName} onChange={(event) => setDraft({ ...draft, sectionName: event.target.value, studentId: '' })}>
                  <option value="">Choose a section</option>
                  {withCurrent(scopedSectionList, draft.sectionName).map((name) => <option key={name} value={name}>{name}</option>)}
                </select>
              </label>
              {draft.targetMode === 'student' && (
                <label className="control-field">
                  <span>Student</span>
                  <select value={draft.studentId} onChange={(event) => setDraft({ ...draft, studentId: event.target.value })}>
                    <option value="">{students.length ? 'Choose the student' : 'No students in this class and section'}</option>
                    {students.map((student) => <option key={student.id} value={student.id}>{student.full_name}</option>)}
                  </select>
                </label>
              )}
              <label className="control-field">
                <span>Title / caption</span>
                <input value={draft.title} onChange={(event) => setDraft({ ...draft, title: event.target.value })} placeholder="e.g. Science fair — Grade 5" maxLength={120} />
              </label>
              <label className="control-field">
                <span>Note for the parents (optional)</span>
                <textarea value={draft.caption} onChange={(event) => setDraft({ ...draft, caption: event.target.value })} rows={2} placeholder="A short line the family will read with the photo or video." />
              </label>
            </div>

            <div className="gallery-upload-set">
              <div className="gallery-preview">
                {preparing ? (
                  <div className="gallery-preview-empty"><Loader2 size={22} className="auth-spinner" /><span>Preparing your file…</span></div>
                ) : media ? (
                  media.type === 'video'
                    ? <video src={media.url} controls playsInline />
                    : <img src={media.url} alt="Preview" />
                ) : (
                  <div className="gallery-preview-empty">
                    <ImageIcon size={30} />
                    <span>No photo or video chosen yet</span>
                    <small>Use your device gallery, or the camera for a live capture.</small>
                  </div>
                )}
              </div>

              <div className="gallery-upload-actions">
                <button type="button" className="secondary-button" onClick={() => galleryInput.current?.click()}>
                  <ImageIcon size={15} /> Choose photo or video
                </button>
                <button type="button" className="secondary-button" onClick={() => cameraInput.current?.click()}>
                  <Camera size={15} /> Take with camera
                </button>
                {media && (
                  <button type="button" className="secondary-button" onClick={() => { setMedia(null); if (galleryInput.current) galleryInput.current.value = ''; if (cameraInput.current) cameraInput.current.value = ''; }}>
                    <X size={15} /> Clear
                  </button>
                )}
              </div>

              <input
                ref={galleryInput}
                type="file"
                accept="image/*,video/*"
                className="gallery-file-input"
                onChange={(event) => void onFilePicked(event.target.files?.[0])}
              />
              <input
                ref={cameraInput}
                type="file"
                accept="image/*,video/*"
                capture="environment"
                className="gallery-file-input"
                onChange={(event) => void onFilePicked(event.target.files?.[0])}
              />

              {media && <span className="gallery-file-name">{mediaTypeLabel(media.type)} · {media.fileName}</span>}
            </div>
          </div>

          {formError && <p className="fee-error">{formError}</p>}

          <div className="gallery-share-foot">
            <p className="fee-hint">Every upload starts as <strong>Pending Admin Approval</strong> and is hidden from parents until an administrator approves it.</p>
            <div className="live-request-buttons">
              <button type="button" className="secondary-button" onClick={resetForm} disabled={saving}>Clear</button>
              <button type="button" className="primary-button" onClick={() => void submit()} disabled={saving || preparing}>
                {saving ? <Loader2 size={16} className="auth-spinner" /> : <Upload size={16} />} Share for approval
              </button>
            </div>
          </div>
        </section>
      )}

      {tab === 'mine' && (
        <section className="live-panel">
          <div className="live-panel-head">
            <div><span className="eyebrow">My uploads</span><h3>{mine.length} item{mine.length === 1 ? '' : 's'}</h3></div>
            <p className="live-panel-note">Each item shows its approval status. Only approved items are visible to parents.</p>
          </div>
          {loading ? <p className="empty-state">Loading your uploads…</p> : mine.length === 0 ? (
            <p className="empty-state">You have not shared anything yet. Use the “Share Media” tab to add a photo or video.</p>
          ) : (
            <div className="gallery-grid">
              {mine.map((item) => (
                <article className="gallery-card" key={item.id}>
                  <button type="button" className="gallery-card-media" onClick={() => setViewing(item)}>
                    {item.media_type === 'video'
                      ? <><video src={item.media_url} muted playsInline /><span className="gallery-play"><Video size={20} /></span></>
                      : <img src={item.media_url} alt={item.title} />}
                  </button>
                  <div className="gallery-card-body">
                    <span className={statusClass(item.status)}>{statusLabel(item.status)}</span>
                    <strong>{item.title}</strong>
                    <small>{item.target_type === 'class' ? `Whole class · ${item.class_name} ${item.section_name}` : item.student_name} · {new Date(item.created_at).toLocaleDateString(undefined, { day: '2-digit', month: 'short', year: 'numeric' })}</small>
                  </div>
                  {item.status === 'pending' && (
                    <div className="gallery-card-actions">
                      <button type="button" className="live-mini danger" onClick={() => void remove(item)} disabled={busyId === item.id}>
                        <Trash2 size={13} /> Withdraw
                      </button>
                    </div>
                  )}
                </article>
              ))}
            </div>
          )}
        </section>
      )}

      {tab === 'approvals' && isAdmin && (
        <section className="live-panel">
          <div className="live-panel-head">
            <div><span className="eyebrow">Approval queue</span><h3>{pending.length} item{pending.length === 1 ? '' : 's'} waiting for approval</h3></div>
            <p className="live-panel-note">Approve to publish it to the family and send them a notice, or reject to remove it so it never reaches the parent portal.</p>
          </div>
          {loading ? <p className="empty-state">Loading the approval queue…</p> : pending.length === 0 ? (
            <p className="empty-state">Nothing is waiting for approval. New uploads from teachers and the accountant appear here.</p>
          ) : (
            <ul className="gallery-approval-list">
              {pending.map((item) => (
                <li className="gallery-approval-row" key={item.id}>
                  <button type="button" className="gallery-approval-thumb" onClick={() => setViewing(item)} title="Open full preview">
                    {item.media_type === 'video'
                      ? <><video src={item.media_url} muted playsInline /><span className="gallery-play"><Video size={18} /></span></>
                      : <img src={item.media_url} alt={item.title} />}
                  </button>
                  <div className="gallery-approval-info">
                    <div className="gallery-approval-top">
                      <strong>{item.title}</strong>
                      <span className={statusClass(item.status)}>{statusLabel(item.status)}</span>
                    </div>
                    {item.caption && <p>{item.caption}</p>}
                    <div className="gallery-approval-facts">
                      <span><Upload size={12} /> {item.uploader_name} · {uploaderRoleLabel(item.uploader_role)}</span>
                      <span><ImageIcon size={12} /> {item.target_type === 'class' ? `Whole class · ${item.class_name} ${item.section_name}` : `${item.student_name} · ${item.class_name} ${item.section_name}`}</span>
                      <span>{mediaTypeLabel(item.media_type)} · {new Date(item.created_at).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' })}</span>
                    </div>
                  </div>
                  <div className="gallery-approval-actions">
                    <button type="button" className="live-approve" onClick={() => void decide(item, 'approved')} disabled={busyId === item.id}>
                      <CheckCircle2 size={15} /> Approve &amp; Publish
                    </button>
                    <button type="button" className="live-reject" onClick={() => void decide(item, 'rejected')} disabled={busyId === item.id}>
                      <Trash2 size={15} /> Reject / Delete
                    </button>
                    <button type="button" className="live-mini" onClick={() => setViewing(item)}>
                      <ImageIcon size={13} /> Preview
                    </button>
                  </div>
                </li>
              ))}
            </ul>
          )}
        </section>
      )}

      {viewing && <MediaLightbox item={viewing} onClose={() => setViewing(null)} />}
    </div>
  );
}
