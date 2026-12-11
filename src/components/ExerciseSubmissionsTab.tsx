import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  CalendarClock, Check, ClipboardList, FileUp, Loader as Loader2, Lock, MessageSquareWarning,
  Printer, Star, ThumbsDown, TriangleAlert, X,
} from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { useClassSections } from '@/lib/classSections';
import { useSchoolData } from '@/lib/schoolData';
import { SchoolLogo } from '@/components/SchoolLogo';
import { usePrintSheet } from '@/lib/usePrintSheet';
import { SCHOOL_NAME } from '@/lib/noticeText';
import { supabase } from '@/lib/supabase';
import {
  assignExerciseTask, extendExerciseDeadline, fetchExerciseSubmissions, fetchExerciseTasks,
  fineExerciseTask, isPastDeadline, reviewExercise, submitExercise, todayKey, warnExerciseTask,
  type ExerciseReviewAction, type ExerciseSubmission, type ExerciseTask,
} from '@/lib/exerciseSubmissions';

const money = (value: number) => `Rs ${Math.round(Number(value) || 0).toLocaleString()}`;

type TeacherOption = { id: string; full_name: string };

type ReviewTarget = {
  task: ExerciseTask;
  submission: ExerciseSubmission | null;
};

const statusPill = (task: ExerciseTask) => {
  if (task.status === 'locked') return <span className="exercise-pill exercise-locked"><Lock size={12} /> Approved &amp; Locked</span>;
  if (isPastDeadline(task)) return <span className="exercise-pill exercise-expired"><TriangleAlert size={12} /> Deadline Expired — Upload Locked</span>;
  return <span className="exercise-pill exercise-open"><CalendarClock size={12} /> Due {task.deadline}</span>;
};

// Pre-Term Exercise Submission & Review: the office assigns exercise-preparation tasks,
// teachers upload their solved pages before the deadline, and every submission is
// approved (and permanently locked) or returned for correction. Hidden from Accountant,
// students and parents.
export function ExerciseSubmissionsTab({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const { classes, sectionsFor } = useClassSections();
  const { students } = useSchoolData();
  const isManager = profile?.role === 'admin' || profile?.role === 'office_assistant';
  const isTeacher = profile?.role === 'teacher';

  const [tasks, setTasks] = useState<ExerciseTask[]>([]);
  const [submissions, setSubmissions] = useState<ExerciseSubmission[]>([]);
  const [teachers, setTeachers] = useState<TeacherOption[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [reviewTarget, setReviewTarget] = useState<ReviewTarget | null>(null);
  const [printing, setPrinting] = useState(false);

  // Manager's assign form.
  const [form, setForm] = useState({ className: '', sectionName: '', subject: '', unitChapter: '', teacherId: '', deadline: todayKey() });
  // Teacher's upload workspace.
  const [workTask, setWorkTask] = useState<string | null>(null);
  const [workText, setWorkText] = useState('');
  const [workPages, setWorkPages] = useState<string[]>([]);

  const load = useCallback(async () => {
    setLoading(true);
    const { tasks: rows, error: tasksError } = await fetchExerciseTasks();
    const { submissions: subs, error: subsError } = await fetchExerciseSubmissions(rows.map((task) => task.id));
    setTasks(rows);
    setSubmissions(subs);
    setError(tasksError ?? subsError);
    setLoading(false);
  }, []);

  useEffect(() => { void load(); }, [load]);

  useEffect(() => {
    if (!isManager) return;
    let active = true;
    void (async () => {
      const { data } = await supabase.from('user_profiles').select('id, full_name').eq('role', 'teacher').eq('status', 'active').order('full_name');
      if (active) setTeachers((data ?? []) as TeacherOption[]);
    })();
    return () => { active = false; };
  }, [isManager]);

  const latestByTask = useMemo(() => {
    const map = new Map<string, ExerciseSubmission>();
    for (const row of submissions) {
      if (!map.has(row.task_id)) map.set(row.task_id, row);
    }
    return map;
  }, [submissions]);

  const visibleTasks = useMemo(() => {
    if (!isTeacher) return tasks;
    return tasks.filter((task) => task.assigned_to === profile?.id);
  }, [tasks, isTeacher, profile?.id]);

  const sectionOptions = form.className ? sectionsFor(form.className) : [];

  const setField = (key: keyof typeof form, value: string) => setForm((current) => ({ ...current, [key]: value }));

  const assign = async () => {
    if (!form.className) { onToast('Choose the class.'); return; }
    if (!form.subject.trim()) { onToast('Enter the subject.'); return; }
    if (!form.teacherId) { onToast('Choose the teacher.'); return; }
    if (!form.deadline) { onToast('Choose the submission deadline.'); return; }
    setSaving(true);
    const { error: saveError } = await assignExerciseTask({
      className: form.className,
      sectionName: form.sectionName,
      subject: form.subject.trim(),
      unitChapter: form.unitChapter.trim(),
      teacherId: form.teacherId,
      deadline: form.deadline,
    });
    setSaving(false);
    if (saveError) { onToast(saveError); return; }
    onToast('Exercise assigned — the teacher can now upload their solved work.');
    setForm((current) => ({ ...current, subject: '', unitChapter: '' }));
    void load();
  };

  const openWork = (task: ExerciseTask) => {
    const latest = latestByTask.get(task.id);
    setWorkTask(task.id);
    setWorkText(latest?.content_text ?? '');
    setWorkPages(latest?.pages ?? []);
  };

  const readPages = (files: FileList | null) => {
    if (!files || files.length === 0) return;
    Array.from(files).slice(0, 6 - workPages.length).forEach((file) => {
      const reader = new FileReader();
      reader.onload = () => {
        if (typeof reader.result === 'string') setWorkPages((current) => [...current, reader.result as string].slice(0, 6));
      };
      reader.readAsDataURL(file);
    });
  };

  const submitWork = async () => {
    if (!workTask) return;
    if (workText.trim() === '' && workPages.length === 0) { onToast('Add the solved text or at least one page photo.'); return; }
    setSaving(true);
    const { error: saveError } = await submitExercise(workTask, workText.trim(), workPages);
    setSaving(false);
    if (saveError) { onToast(saveError); return; }
    onToast('Submitted for review — the office will look it over.');
    setWorkTask(null);
    setWorkText('');
    setWorkPages([]);
    void load();
  };

  const takeReviewAction = async (action: ExerciseReviewAction, payload?: { stars?: number; remarks?: string; contentText?: string; pages?: string[] }) => {
    if (!reviewTarget) return;
    setSaving(true);
    const { error: saveError } = await reviewExercise({
      taskId: reviewTarget.task.id,
      action,
      stars: payload?.stars,
      remarks: payload?.remarks ?? '',
      contentText: payload?.contentText,
      pages: payload?.pages,
    });
    setSaving(false);
    if (saveError) { onToast(saveError); return; }
    if (action === 'approve') onToast('Approved & locked — the teacher can use it in class but can no longer change it.');
    else if (action === 'return') onToast('Returned to the teacher with your remarks.');
    else onToast('Corrected version recorded and locked.');
    setReviewTarget(null);
    void load();
  };

  const extend = async (task: ExerciseTask) => {
    const next = window.prompt('New deadline date (YYYY-MM-DD):', task.deadline);
    if (!next) return;
    const { error: saveError } = await extendExerciseDeadline(task.id, next);
    if (saveError) { onToast(saveError); return; }
    onToast(`Deadline extended to ${next} — the teacher can upload again.`);
    void load();
  };

  const warn = async (task: ExerciseTask) => {
    const note = window.prompt('Warning note for the teacher:', 'Exercise not submitted by the deadline.');
    if (note === null) return;
    const { error: saveError } = await warnExerciseTask(task.id, note);
    if (saveError) { onToast(saveError); return; }
    onToast('Warning recorded — it will show on the Teacher Performance Board.');
    void load();
  };

  const fine = async (task: ExerciseTask) => {
    const raw = window.prompt('Fine amount in Rs (deducted from monthly salary):', '200');
    if (raw === null) return;
    const amount = Number(raw);
    if (!Number.isFinite(amount) || amount <= 0) { onToast('Enter the fine amount in Rs.'); return; }
    const { error: saveError } = await fineExerciseTask(task.id, amount);
    if (saveError) { onToast(saveError); return; }
    onToast(`Fine of ${money(amount)} recorded — it will be deducted from the monthly salary.`);
    void load();
  };

  const printContent = useMemo(() => (
    <div className="print-sheet">
      <div className="print-sheet-header">
        <SchoolLogo alt="SchoolDesk" />
        <div>
          <h1>{SCHOOL_NAME}</h1>
          <p>Exercise Submission &amp; Review Register</p>
        </div>
      </div>
      <div className="print-sheet-meta">
        <div><strong>Report date:</strong> {todayKey()}</div>
        <div><strong>Exercises listed:</strong> {visibleTasks.length}</div>
        <div><strong>Approved &amp; locked:</strong> {visibleTasks.filter((task) => task.status === 'locked').length}</div>
        <div><strong>Awaiting submission:</strong> {visibleTasks.filter((task) => task.status === 'open' && !latestByTask.get(task.id)).length}</div>
      </div>
      <table className="print-sheet-table">
        <thead>
          <tr><th>Class</th><th>Subject</th><th>Unit / Chapter</th><th>Teacher</th><th>Deadline</th><th>Status</th><th>Review</th></tr>
        </thead>
        <tbody>
          {visibleTasks.map((task) => {
            const latest = latestByTask.get(task.id);
            return (
              <tr key={task.id}>
                <td>{task.class_name}{task.section_name ? ` · ${task.section_name}` : ''}</td>
                <td>{task.subject}</td>
                <td>{task.unit_chapter || '—'}</td>
                <td>{task.assigned_to_name}</td>
                <td>{task.deadline}</td>
                <td>{task.status === 'locked' ? 'Approved & Locked' : isPastDeadline(task) ? 'Deadline expired' : 'Open'}</td>
                <td>
                  {task.status === 'locked'
                    ? `Approved by ${latest?.reviewed_by_name || 'office'}${latest?.stars ? ` · ${latest.stars} star${latest.stars === 1 ? '' : 's'}` : ''}`
                    : latest
                      ? latest.review_status === 'returned' ? `Returned: ${latest.review_remarks || '—'}` : 'Submitted, awaiting review'
                      : task.warning_issued ? 'Warning issued' : 'Not yet submitted'}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
      <div className="print-sheet-signatures">
        <div>Checked by (Office Assistant)</div>
        <div>Principal</div>
      </div>
    </div>
  ), [visibleTasks, latestByTask]);

  const printSheet = usePrintSheet(printing, printContent);

  return (
    <div>
      {printSheet}
      {isManager && (
        <section className="panel diary-entry-panel">
          <div className="panel-header">
            <div>
              <span className="eyebrow"><ClipboardList size={14} /> Assign exercise</span>
              <h2>New pre-term exercise task</h2>
              <p className="panel-subtitle">Give a teacher a unit to prepare and solve. The upload locks itself when the deadline passes.</p>
            </div>
            <button className="secondary-button" onClick={() => { setPrinting(true); window.setTimeout(() => { window.print(); setPrinting(false); }, 150); }}>
              <Printer size={16} /> Print Register (A4)
            </button>
          </div>
          <div className="diary-entry-form">
            <label className="control-field">Class
              <select value={form.className} onChange={(event) => { setField('className', event.target.value); setField('sectionName', ''); }}>
                <option value="">Choose class…</option>
                {classes.map((option) => <option key={option} value={option}>{option}</option>)}
              </select>
            </label>
            <label className="control-field">Section
              <select value={form.sectionName} onChange={(event) => setField('sectionName', event.target.value)}>
                <option value="">All sections</option>
                {sectionOptions.map((option) => <option key={option} value={option}>{option}</option>)}
              </select>
            </label>
            <label className="control-field">Subject
              <input value={form.subject} onChange={(event) => setField('subject', event.target.value)} placeholder="e.g. Mathematics" />
            </label>
            <label className="control-field">Unit / Chapter
              <input value={form.unitChapter} onChange={(event) => setField('unitChapter', event.target.value)} placeholder="e.g. Chapter 4 — Fractions" />
            </label>
            <label className="control-field">Teacher
              <select value={form.teacherId} onChange={(event) => setField('teacherId', event.target.value)}>
                <option value="">Choose teacher…</option>
                {teachers.map((option) => <option key={option.id} value={option.id}>{option.full_name}</option>)}
              </select>
            </label>
            <label className="control-field">Submission deadline
              <input type="date" value={form.deadline} onChange={(event) => setField('deadline', event.target.value)} />
            </label>
          </div>
          <button className="primary-button" onClick={() => void assign()} disabled={saving}>
            {saving ? <Loader2 size={16} className="auth-spinner" /> : <Check size={16} />} Assign exercise
          </button>
        </section>
      )}

      <section className="panel">
        <div className="panel-header">
          <div>
            <span className="eyebrow"><FileUp size={14} /> {isManager ? 'All exercise tasks' : 'My exercises'}</span>
            <h2>{isManager ? 'Submission & review register' : 'Submit your solved work'}</h2>
            <p className="panel-subtitle">
              {isManager
                ? 'Open a submitted exercise to approve & lock it, return it for correction, or record a warning or fine.'
                : 'Upload page photos or type your solved work, then press Submit for Review before the deadline.'}
            </p>
          </div>
        </div>

        {loading && <p className="empty-state"><Loader2 size={16} className="auth-spinner" /> Loading exercises…</p>}
        {error && <p className="dmc-warning">{error}</p>}
        {!loading && !error && visibleTasks.length === 0 && (
          <p className="empty-state large">
            {isManager ? 'No exercises assigned yet. Use the form above to assign the first one.' : 'No exercises assigned to you yet. The office assigns them here.'}
          </p>
        )}

        <div className="exercise-task-list">
          {visibleTasks.map((task) => {
            const latest = latestByTask.get(task.id) ?? null;
            const expired = isPastDeadline(task);
            const locked = task.status === 'locked';
            const mine = workTask === task.id;
            return (
              <div key={task.id} className="exercise-task-card">
                <div className="exercise-task-head">
                  <div>
                    <strong>{task.subject}</strong>
                    <span className="muted"> · {task.class_name}{task.section_name ? ` · ${task.section_name}` : ''}</span>
                    {task.unit_chapter && <span className="muted"> · {task.unit_chapter}</span>}
                  </div>
                  <div className="exercise-task-flags">
                    {statusPill(task)}
                    {task.warning_issued && <span className="exercise-pill exercise-warned"><MessageSquareWarning size={12} /> Warning issued</span>}
                    {task.fined && task.fine_amount ? <span className="exercise-pill exercise-fined"><TriangleAlert size={12} /> Fine {money(task.fine_amount)}</span> : null}
                    {latest?.review_status === 'returned' && !locked && <span className="exercise-pill exercise-returned"><ThumbsDown size={12} /> Returned for correction</span>}
                    {latest?.stars ? <span className="exercise-pill exercise-praised"><Star size={12} /> {latest.stars}</span> : null}
                  </div>
                </div>
                <small className="muted">
                  Assigned to {task.assigned_to_name} · deadline {task.deadline}
                  {latest ? ` · last submission ${latest.updated_at.slice(0, 10)}` : ' · nothing submitted yet'}
                </small>

                {latest && (latest.content_text || latest.pages.length > 0) && (
                  <div className="exercise-preview">
                    {latest.content_text && <p className="exercise-preview-text">{latest.content_text}</p>}
                    {latest.pages.length > 0 && (
                      <div className="exercise-page-strip">
                        {latest.pages.map((page, index) => (
                          <img key={`${task.id}-${index}`} src={page} alt={`Page ${index + 1}`} />
                        ))}
                      </div>
                    )}
                  </div>
                )}

                {isTeacher && !locked && !expired && mine && (
                  <div className="exercise-workspace">
                    <textarea
                      className="diary-lesson-input"
                      rows={3}
                      value={workText}
                      onChange={(event) => setWorkText(event.target.value)}
                      placeholder="Type the solved exercise here, or add page photos below…"
                    />
                    <label className="secondary-button exercise-upload-label">
                      <FileUp size={15} /> Add page photos (up to 6)
                      <input type="file" accept="image/*" multiple hidden onChange={(event) => readPages(event.target.files)} />
                    </label>
                    {workPages.length > 0 && (
                      <div className="exercise-page-strip">
                        {workPages.map((page, index) => (
                          <span key={index} className="exercise-page-thumb">
                            <img src={page} alt={`Page ${index + 1}`} />
                            <button type="button" className="close-button exercise-page-remove" onClick={() => setWorkPages((current) => current.filter((_, i) => i !== index))} aria-label="Remove page"><X size={12} /></button>
                          </span>
                        ))}
                      </div>
                    )}
                    <div className="exercise-actions">
                      <button className="primary-button" onClick={() => void submitWork()} disabled={saving}>
                        {saving ? <Loader2 size={16} className="auth-spinner" /> : <Check size={16} />} Submit for Review
                      </button>
                      <button className="secondary-button" onClick={() => { setWorkTask(null); setWorkPages([]); }}><X size={15} /> Cancel</button>
                    </div>
                  </div>
                )}

                {isTeacher && !locked && !expired && !mine && (
                  <div className="exercise-actions">
                    <button className="primary-button" onClick={() => openWork(task)}>
                      <FileUp size={15} /> {latest ? 'Update submission' : 'Upload & Submit'}
                    </button>
                  </div>
                )}

                {isTeacher && expired && !locked && (
                  <p className="diary-fine-note"><Lock size={14} /> Deadline Expired — Upload Locked. Ask the office to extend the deadline if you still need to submit.</p>
                )}

                {isManager && !locked && (
                  <div className="exercise-actions">
                    <button className="secondary-button" onClick={() => setReviewTarget({ task, submission: latest })} disabled={!latest}>
                      <ClipboardList size={15} /> Review submission
                    </button>
                    <button className="secondary-button" onClick={() => void extend(task)}>
                      <CalendarClock size={15} /> Extend deadline
                    </button>
                    <button className="secondary-button" onClick={() => void warn(task)} disabled={task.warning_issued}>
                      <MessageSquareWarning size={15} /> {task.warning_issued ? 'Warning issued' : 'Issue warning'}
                    </button>
                    <button className="secondary-button" onClick={() => void fine(task)} disabled={task.fined}>
                      <TriangleAlert size={15} /> {task.fined ? 'Fine recorded' : 'Optional fine'}
                    </button>
                  </div>
                )}

                {locked && <p className="exercise-locked-note"><Lock size={13} /> Approved &amp; locked for everyone — the teacher can use it for class but can never edit, replace or delete it.</p>}
              </div>
            );
          })}
        </div>
      </section>

      {reviewTarget && (
        <ReviewModal
          target={reviewTarget}
          onClose={() => setReviewTarget(null)}
          saving={saving}
          onAction={takeReviewAction}
        />
      )}
    </div>
  );
}

type ReviewModalProps = {
  target: ReviewTarget;
  onClose: () => void;
  saving: boolean;
  onAction: (action: ExerciseReviewAction, payload?: { stars?: number; remarks?: string; contentText?: string; pages?: string[] }) => Promise<void>;
};

function ReviewModal({ target, onClose, saving, onAction }: ReviewModalProps) {
  const { task, submission } = target;
  const [action, setAction] = useState<ExerciseReviewAction>('approve');
  const [stars, setStars] = useState(3);
  const [remarks, setRemarks] = useState(submission?.review_remarks ?? '');
  const [correctText, setCorrectText] = useState(submission?.content_text ?? '');
  const [correctPages, setCorrectPages] = useState<string[]>([]);

  const readPages = (files: FileList | null) => {
    if (!files || files.length === 0) return;
    Array.from(files).slice(0, 6 - correctPages.length).forEach((file) => {
      const reader = new FileReader();
      reader.onload = () => {
        if (typeof reader.result === 'string') setCorrectPages((current) => [...current, reader.result as string].slice(0, 6));
      };
      reader.readAsDataURL(file);
    });
  };

  return (
    <div className="notice-overlay" onClick={onClose}>
      <section className="notice-modal diary-verify-modal" onClick={(event) => event.stopPropagation()}>
        <div className="notice-preview-top">
          <div>
            <span className="eyebrow"><ClipboardList size={14} /> Review submission</span>
            <h2>{task.subject} · {task.class_name}{task.section_name ? ` · ${task.section_name}` : ''}</h2>
            <small>{task.unit_chapter || '—'} · {task.assigned_to_name} · deadline {task.deadline}</small>
          </div>
          <button className="close-button" onClick={onClose} aria-label="Close"><X size={18} /></button>
        </div>

        <div className="exercise-preview">
          {submission?.content_text && <p className="exercise-preview-text">{submission.content_text}</p>}
          {submission && submission.pages.length > 0 && (
            <div className="exercise-page-strip">
              {submission.pages.map((page, index) => (
                <img key={index} src={page} alt={`Page ${index + 1}`} />
              ))}
            </div>
          )}
          {submission && submission.content_text === '' && submission.pages.length === 0 && (
            <p className="muted">Nothing was written on this submission.</p>
          )}
        </div>

        <div className="diary-verify-form">
          <label className="control-field">Decision
            <select value={action} onChange={(event) => setAction(event.target.value as ExerciseReviewAction)}>
              <option value="approve">Approve &amp; Lock (Okay for Class)</option>
              <option value="return">Return with Mistakes</option>
              <option value="correct">Correct &amp; Approve</option>
            </select>
          </label>
          {action === 'approve' && (
            <label className="control-field">Praise stars (optional)
              <select value={stars} onChange={(event) => setStars(Number(event.target.value))}>
                <option value={0}>No stars</option>
                {[1, 2, 3, 4, 5].map((count) => <option key={count} value={count}>{'⭐'.repeat(count)} ({count})</option>)}
              </select>
            </label>
          )}
          {action === 'correct' && (
            <>
              <label className="control-field diary-remarks-field">Corrected text
                <textarea rows={3} value={correctText} onChange={(event) => setCorrectText(event.target.value)} placeholder="Type the corrected version…" />
              </label>
              <label className="control-field diary-remarks-field">
                <span className="exercise-upload-label"><FileUp size={14} /> Corrected page photos (optional)</span>
                <input type="file" accept="image/*" multiple onChange={(event) => readPages(event.target.files)} />
              </label>
            </>
          )}
          <label className="control-field diary-remarks-field">Remarks
            <textarea rows={2} value={remarks} onChange={(event) => setRemarks(event.target.value)} placeholder="What did you check? e.g. Q3 needs the working shown." />
          </label>
        </div>

        {action === 'approve' && (
          <p className="diary-fine-note"><Lock size={14} /> Approving locks this exercise permanently — the teacher will be able to view and use it in class but can never edit, replace or delete it.</p>
        )}
        {action === 'return' && (
          <p className="diary-fine-note"><ThumbsDown size={14} /> The teacher can re-submit any time before the deadline{isPastDeadline(task) ? ' — which has passed, so extend it first' : ''}.</p>
        )}

        <div className="notice-preview-actions">
          <button
            className="primary-button"
            disabled={saving || (action === 'correct' && correctText.trim() === '' && correctPages.length === 0)}
            onClick={() => void onAction(action, {
              stars: action === 'approve' ? stars : undefined,
              remarks,
              contentText: action === 'correct' ? correctText.trim() : undefined,
              pages: action === 'correct' ? correctPages : undefined,
            })}
          >
            {saving ? <Loader2 size={16} className="auth-spinner" /> : action === 'approve' ? <Lock size={16} /> : <Check size={16} />}
            {action === 'approve' ? 'Approve & Lock' : action === 'return' ? 'Return to teacher' : 'Correct & Approve'}
          </button>
          <button className="secondary-button" onClick={onClose}><X size={15} /> Cancel</button>
        </div>
      </section>
    </div>
  );
}
