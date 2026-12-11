import { useEffect, useMemo, useRef, useState } from 'react';
import {
  Check, Eye, FileDown, FileText, Lock, LockOpen, Pencil, Plus, Printer,
  Save, ScrollText, Sparkles, Trash2, X,
} from 'lucide-react';
import { SCHOOL_NAME } from '@/lib/noticeText';
import { sanitisePaper, paperMarksTotal, sectionMarksTotal, stripOptionLabel, type Paper, type PaperQuestion, type PaperSection } from '@/lib/quizPaper';
import { requestPaper } from '@/lib/assistantGemini';
import { usePrintSheet } from '@/lib/usePrintSheet';
import { useAuth, type UserRole } from '@/lib/auth';
import { useClassOptions } from '@/lib/classSections';
import { isPaperChecker } from '@/lib/paperChecking';
import { SchoolLogo } from '@/components/SchoolLogo';
import {
  canSeal, deletePaper, fetchPaperAudit, fetchSavedPapers, isVaultAdmin, paperWatermark,
  releasePaper, savePaper, savedToPaper, sealPaper, updatePaper,
  type PaperAuditEntry, type SavedPaper,
} from '@/lib/paperVault';

type Toast = (message: string) => void;

const STATUS_LABEL: Record<string, string> = {
  draft: 'Draft',
  sealed: 'Sealed — Submitted to Admin',
  released: 'Released',
};

// The A4 print sheet: only this block prints, so the browser's print dialog produces the
// paper exactly as it will be photocopied, with the confidential watermark in the footer.
function PaperPrintSheet({ paper, watermark }: { paper: Paper; watermark: string }) {
  return (
    <div className="print-only qp-sheet">
      <header className="qp-sheet-head">
        <SchoolLogo alt={`${SCHOOL_NAME} logo`} />
        <div>
          <strong>{SCHOOL_NAME}</strong>
          <span>{paper.title}</span>
        </div>
      </header>
      <div className="qp-sheet-meta">
        {paper.subject && <span><b>Subject:</b> {paper.subject}</span>}
        {paper.className && <span><b>Class:</b> {paper.className}</span>}
        {paper.timeAllowed && <span><b>Time:</b> {paper.timeAllowed}</span>}
        {paper.totalMarks && <span><b>Total marks:</b> {paper.totalMarks}</span>}
      </div>
      <div className="qp-sheet-lines">
        <span>Name: ______________________</span>
        <span>Roll no.: ____________</span>
      </div>
      {paper.instructions.length > 0 && (
        <div className="qp-sheet-instructions">
          <b>Instructions</b>
          <ul>{paper.instructions.map((line) => <li key={line}>{line}</li>)}</ul>
        </div>
      )}
      {paper.sections.map((section) => (
        <section className="qp-sheet-section" key={section.heading}>
          <h4>{section.heading}</h4>
          {section.instructions && <p className="qp-sheet-note">{section.instructions}</p>}
          <ol>
            {section.questions.map((question, index) => (
              <li key={`${question.question}-${index}`}>
                <span className="qp-sheet-question">
                  {question.question}
                  {question.marks && <em> [{question.marks}]</em>}
                </span>
                {question.options.length > 0 && (
                  <ul className="qp-sheet-options">
                    {question.options.map((option, index) => <li key={`${index}-${option}`}>{stripOptionLabel(option)}</li>)}
                  </ul>
                )}
                <span className="qp-sheet-answer-line" />
              </li>
            ))}
          </ol>
        </section>
      ))}
      {watermark && <footer className="qp-sheet-watermark">{watermark}</footer>}
    </div>
  );
}

// The answer key is a separate sheet so the question paper and the key never print together.
function KeyPrintSheet({ paper, watermark }: { paper: Paper; watermark: string }) {
  return (
    <div className="print-only qp-sheet qp-key-sheet">
      <header className="qp-sheet-head">
        <SchoolLogo alt={`${SCHOOL_NAME} logo`} />
        <div>
          <strong>{SCHOOL_NAME}</strong>
          <span>Answer key — {paper.title}</span>
        </div>
      </header>
      {paper.sections.map((section) => (
        <section className="qp-sheet-section" key={section.heading}>
          <h4>{section.heading}</h4>
          <ol>
            {section.questions.map((question, index) => (
              <li key={`${question.answer}-${index}`}>{question.answer || '—'}</li>
            ))}
          </ol>
        </section>
      ))}
      {watermark && <footer className="qp-sheet-watermark">{watermark}</footer>}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Generator tab
// ---------------------------------------------------------------------------

function GeneratorTab({ onToast, onSaved }: { onToast: Toast; onSaved: () => void }) {
  const { profile } = useAuth();
  const classNames = useClassOptions();
  const [className, setClassName] = useState(classNames[0] ?? 'Class 1');
  const [subject, setSubject] = useState('');
  const [totalMarks, setTotalMarks] = useState('50');
  const [timeAllowed, setTimeAllowed] = useState('2 hours');
  const [chapter, setChapter] = useState('');
  const [busy, setBusy] = useState(false);
  const [saving, setSaving] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [paper, setPaper] = useState<Paper | null>(null);
  const fileRef = useRef<HTMLInputElement | null>(null);

  const updatePaperField = (field: 'totalMarks' | 'timeAllowed' | 'subject', value: string) => {
    if (field === 'subject') setSubject(value);
    else if (field === 'timeAllowed') setTimeAllowed(value);
    else setTotalMarks(value);
    setPaper((current) => (current ? { ...current, [field]: value } : current));
  };

  // The watermark is stamped when the paper is printed, so a print made next week carries
  // that day and time, not the day the paper was written.
  const watermark = useMemo(
    () => (paper ? paperWatermark(profile ? profile.role : '', profile?.full_name ?? '') : ''),
    [paper, profile],
  );

  usePrintSheet(paper !== null, paper ? <PaperPrintSheet paper={paper} watermark={watermark} /> : null);

  const generate = async () => {
    if (!profile) return;
    if (!chapter.trim() && !fileRef.current?.files?.length) {
      setNotice('Type the lesson or chapter the paper should cover, or attach a photo of the page.');
      return;
    }
    setBusy(true);
    setNotice(null);
    const instruction = [
      `Create a structured question paper for ${className}, subject: ${subject || 'general'}.`,
      `Total marks ${totalMarks}, time allowed ${timeAllowed}.`,
      'Include three sections: A) Multiple choice questions (MCQs with 4 options each), B) Short questions, C) Long questions.',
      `Lesson / chapter to cover: ${chapter.trim()}`,
    ].join(' ');
    const result = await requestPaper({
      question: instruction,
      role: profile.role,
      today: new Date().toISOString().slice(0, 10),
    });
    setBusy(false);
    if (result.status === 'denied') { setNotice(result.message); return; }
    if (result.status === 'fallback') { setNotice(result.message); return; }
    const built = sanitisePaper({ ...(result.paper as Record<string, unknown>), subject, className, totalMarks, timeAllowed });
    if (!built) { setNotice('The paper came back empty. Try a clearer chapter name.'); return; }
    setPaper(built);
    onToast('Question paper ready — review it, then save it to the vault.');
  };

  const pickImage = async (file: File | undefined) => {
    if (!file || !profile) return;
    setBusy(true);
    setNotice(null);
    const result = await requestPaper({
      question: `Create a structured question paper for ${className}, subject: ${subject || 'general'}. Total marks ${totalMarks}, time allowed ${timeAllowed}. Sections: A) MCQs, B) Short questions, C) Long questions. Base it on the attached page.`,
      role: profile.role,
      today: new Date().toISOString().slice(0, 10),
      image: { mimeType: file.type, base64: await toBase64(file) },
    });
    setBusy(false);
    if (result.status === 'ok') {
      const built = sanitisePaper({ ...(result.paper as Record<string, unknown>), subject, className, totalMarks, timeAllowed });
      if (built) { setPaper(built); onToast('Question paper ready from the page photo.'); return; }
    }
    setNotice(result.status === 'ok' ? 'The paper came back empty. Try a clearer photo.' : result.message);
  };

  const toBase64 = (file: File) => new Promise<string>((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result).split(',')[1] ?? '');
    reader.onerror = () => reject(new Error('read failed'));
    reader.readAsDataURL(file);
  });

  const save = async () => {
    if (!paper || !profile) return;
    setSaving(true);
    const result = await savePaper(paper, { id: profile.id, full_name: profile.full_name, role: profile.role });
    setSaving(false);
    if (result.error) { setNotice(result.error); return; }
    setPaper(null);
    setChapter('');
    onSaved();
    onToast('Paper saved to the vault as a draft.');
  };

  return (
    <div className="qp-generator">
      <div className="qp-form-grid">
        <label className="form-field"><span>Class</span>
          <select value={className} onChange={(event) => setClassName(event.target.value)}>
            {classNames.map((option) => <option key={option} value={option}>{option}</option>)}
          </select>
        </label>
        <label className="form-field"><span>Subject</span>
          <input value={subject} onChange={(event) => updatePaperField('subject', event.target.value)} placeholder="e.g. Science" />
        </label>
        <label className="form-field"><span>Total marks</span>
          <input value={totalMarks} onChange={(event) => updatePaperField('totalMarks', event.target.value)} />
        </label>
        <label className="form-field"><span>Time allowed</span>
          <input value={timeAllowed} onChange={(event) => updatePaperField('timeAllowed', event.target.value)} />
        </label>
      </div>

      <label className="form-field qp-chapter">
        <span>Lesson, chapter or topics the paper should cover</span>
        <textarea rows={3} value={chapter} onChange={(event) => setChapter(event.target.value)}
          placeholder="e.g. Chapter 3 — Photosynthesis: 10 MCQs, 5 short questions, 2 long questions" />
      </label>

      <input ref={fileRef} type="file" accept="image/*" capture="environment" className="qp-file-input"
        onChange={(event) => { void pickImage(event.target.files?.[0]); event.target.value = ''; }} />
      <div className="qp-generator-actions">
        <button className="primary-button" type="button" onClick={() => void generate()} disabled={busy}>
          <Sparkles size={16} /> {busy ? 'Writing the paper…' : 'Generate question paper'}
        </button>
        <button className="ghost-button" type="button" onClick={() => fileRef.current?.click()} disabled={busy}>
          <Plus size={15} /> Generate from a page photo
        </button>
      </div>

      {notice && <p className="qp-notice">{notice}</p>}

      {paper && (
        <div className="qp-preview">
          <div className="qp-preview-head">
            <strong>{paper.title}</strong>
            <span>{[paper.subject, paper.className, paper.timeAllowed, `Total: ${paperMarksTotal(paper)} marks`].filter(Boolean).join(' · ')}</span>
          </div>
          {paper.instructions.length > 0 && (
            <ul className="qp-instructions">{paper.instructions.map((line) => <li key={line}>{line}</li>)}</ul>
          )}
          {paper.sections.map((section) => (
            <section className="qp-section" key={section.heading}>
              <h4>{section.heading}</h4>
              {section.instructions && <p className="qp-section-note">{section.instructions}</p>}
              <ol>
                {section.questions.map((question, index) => (
                  <li key={`${question.question}-${index}`}>
                    <span className="qp-question">{question.question}{question.marks && <em> [{question.marks}]</em>}</span>
                    {question.options.length > 0 && (
                      <ul className="qp-options">{question.options.map((option, index) => <li key={`${index}-${option}`}>{stripOptionLabel(option)}</li>)}</ul>
                    )}
                  </li>
                ))}
              </ol>
            </section>
          ))}
          <section className="qp-section qp-key">
            <h4><FileText size={15} /> Answer key</h4>
            {paper.sections.map((section) => (
              <div key={section.heading}>
                <p className="qp-section-note">{section.heading}</p>
                <ol>{section.questions.map((question, index) => <li key={`${question.answer}-${index}`}>{question.answer || '—'}</li>)}</ol>
              </div>
            ))}
          </section>
          <div className="qp-preview-actions">
            <button className="primary-button" type="button" onClick={() => void save()} disabled={saving}>
              <Save size={16} /> {saving ? 'Saving…' : 'Save to Paper Vault'}
            </button>
            <button className="ghost-button" type="button" onClick={() => setPaper(null)}><X size={15} /> Discard</button>
          </div>
        </div>
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Inline editor used by the saved-papers tab
// ---------------------------------------------------------------------------

const LETTERS = ['A', 'B', 'C', 'D', 'E'] as const;

function blankQuestion(withOptions: boolean): PaperQuestion {
  return {
    question: '',
    options: withOptions ? ['', '', '', ''] : [],
    answer: '',
    marks: withOptions ? '1' : '5',
  };
}

function InlinePaperEditor({ paper, onDone, onCancel }: { paper: Paper; onDone: (next: Paper) => void; onCancel: () => void }) {
  const [draft, setDraft] = useState<Paper>(paper);

  const setSection = (sIndex: number, next: PaperSection) => {
    setDraft((current) => ({
      ...current,
      sections: current.sections.map((section, index) => (index === sIndex ? next : section)),
    }));
  };

  const setQuestion = (sIndex: number, qIndex: number, next: PaperQuestion) => {
    setSection(sIndex, {
      ...draft.sections[sIndex],
      questions: draft.sections[sIndex].questions.map((question, index) => (index === qIndex ? next : question)),
    });
  };

  const addQuestion = (sIndex: number, withOptions: boolean) => {
    setSection(sIndex, {
      ...draft.sections[sIndex],
      questions: [...draft.sections[sIndex].questions, blankQuestion(withOptions)],
    });
  };

  const removeQuestion = (sIndex: number, qIndex: number) => {
    setSection(sIndex, {
      ...draft.sections[sIndex],
      questions: draft.sections[sIndex].questions.filter((_, index) => index !== qIndex),
    });
  };

  const setOption = (sIndex: number, qIndex: number, oIndex: number, value: string) => {
    const question = draft.sections[sIndex].questions[qIndex];
    const options = question.options.map((option, index) => (index === oIndex ? value : option));
    setQuestion(sIndex, qIndex, { ...question, options });
  };

  const isMcq = (question: PaperQuestion) => question.options.length > 0;

  return (
    <div className="qp-inline-editor">
      <label className="form-field"><span>Title</span>
        <input value={draft.title} onChange={(event) => setDraft({ ...draft, title: event.target.value })} />
      </label>
      <div className="qp-form-grid">
        <label className="form-field"><span>Subject</span>
          <input value={draft.subject} onChange={(event) => setDraft({ ...draft, subject: event.target.value })} />
        </label>
        <label className="form-field"><span>Class</span>
          <input value={draft.className} onChange={(event) => setDraft({ ...draft, className: event.target.value })} />
        </label>
        <label className="form-field"><span>Time</span>
          <input value={draft.timeAllowed} onChange={(event) => setDraft({ ...draft, timeAllowed: event.target.value })} />
        </label>
        <label className="form-field"><span>Total marks</span>
          <input value={draft.totalMarks} onChange={(event) => setDraft({ ...draft, totalMarks: event.target.value })} />
        </label>
      </div>
      {draft.sections.map((section, sIndex) => {
        const mcqSection = section.questions.some(isMcq);
        return (
          <section className="qp-section qp-edit-section" key={section.heading}>
            <h4>{section.heading}</h4>
            {section.instructions && <p className="qp-section-note">{section.instructions}</p>}
            {section.questions.map((question, qIndex) => (
              <div className="qp-edit-item" key={qIndex}>
                <button className="qp-item-remove" type="button" title="Remove this item"
                  onClick={() => removeQuestion(sIndex, qIndex)} disabled={section.questions.length === 1}>
                  <Trash2 size={15} />
                </button>
                <textarea className="qp-q-input" rows={2} dir="rtl" value={question.question}
                  placeholder="سوال لکھیں… / Type the question…"
                  onChange={(event) => setQuestion(sIndex, qIndex, { ...question, question: event.target.value })} />
                {isMcq(question) && (
                  <ul className="qp-options qp-edit-options">
                    {question.options.map((option, oIndex) => (
                      <li key={oIndex}>
                        <span className="qp-option-label">{LETTERS[oIndex]})</span>
                        <input className="qp-q-input" dir="rtl" value={stripOptionLabel(option)}
                          onChange={(event) => setOption(sIndex, qIndex, oIndex, event.target.value)} />
                      </li>
                    ))}
                  </ul>
                )}
                <div className="qp-edit-fields">
                  <label className="form-field qp-marks-field"><span>Marks</span>
                    <input className="qp-q-input qp-marks-input" value={question.marks}
                      onChange={(event) => setQuestion(sIndex, qIndex, { ...question, marks: event.target.value })} />
                  </label>
                  {isMcq(question) ? (
                    <label className="form-field qp-answer-field"><span>Correct answer</span>
                      <select className="qp-q-input" value={question.answer}
                        onChange={(event) => setQuestion(sIndex, qIndex, { ...question, answer: event.target.value })}>
                        <option value="">Choose…</option>
                        {question.options.map((option, oIndex) => (
                          <option key={oIndex} value={`${LETTERS[oIndex]}) ${stripOptionLabel(option)}`}>
                            {LETTERS[oIndex]}) {stripOptionLabel(option) || 'Blank'}
                          </option>
                        ))}
                      </select>
                    </label>
                  ) : (
                    <label className="form-field qp-answer-field"><span>Answer / rubric</span>
                      <input className="qp-q-input qp-answer-input" value={question.answer}
                        onChange={(event) => setQuestion(sIndex, qIndex, { ...question, answer: event.target.value })} />
                    </label>
                  )}
                </div>
              </div>
            ))}
            <div className="qp-edit-section-foot">
              <button className="ghost-button" type="button" onClick={() => addQuestion(sIndex, mcqSection)}>
                <Plus size={15} /> {mcqSection ? 'Add MCQ' : 'Add Question / Part'}
              </button>
              <span className="qp-section-marks">Section total: {sectionMarksTotal(section)}</span>
            </div>
          </section>
        );
      })}
      <p className="qp-total-note">Paper total: <b>{paperMarksTotal(draft)}</b> marks (updates automatically)</p>
      <div className="qp-preview-actions">
        <button className="primary-button" type="button" onClick={() => onDone(draft)}><Check size={16} /> Save changes</button>
        <button className="ghost-button" type="button" onClick={onCancel}><X size={15} /> Cancel</button>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Saved Papers tab
// ---------------------------------------------------------------------------

function SavedPapersTab({ papers, onToast, reload, loading, error, onCheckWithAi }: {
  papers: SavedPaper[];
  onToast: Toast;
  reload: () => void;
  loading: boolean;
  error: string | null;
  onCheckWithAi?: (request: { paperId: string; nonce: number }) => void;
}) {
  const { profile } = useAuth();
  const isAdmin = isVaultAdmin(profile?.role);
  const roleSeals = canSeal(profile?.role);
  // Paper Checking Mode is given to the same three roles the assistant itself allows,
  // so the button only appears for the people who can actually use it.
  const canCheck = isPaperChecker(profile?.role) && Boolean(onCheckWithAi);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [savingId, setSavingId] = useState<string | null>(null);
  // The sheet waiting to print: the question paper, or its answer key.
  const [printTarget, setPrintTarget] = useState<{ row: SavedPaper; kind: 'paper' | 'key' } | null>(null);
  const [showAudit, setShowAudit] = useState(false);

  const watermark = useMemo(
    () => paperWatermark(profile ? profile.role : '', profile?.full_name ?? ''),
    [profile],
  );

  const sheet = useMemo(() => {
    if (!printTarget) return null;
    const paper = savedToPaper(printTarget.row);
    return printTarget.kind === 'key'
      ? <KeyPrintSheet paper={paper} watermark={watermark} />
      : <PaperPrintSheet paper={paper} watermark={watermark} />;
  }, [printTarget, watermark]);
  usePrintSheet(printTarget !== null, sheet);

  // The print portal mounts on the next render, so the dialog opens a tick later and the
  // sheet is cleared afterwards, ready for the next print.
  useEffect(() => {
    if (!printTarget) return;
    const timer = window.setTimeout(() => {
      window.print();
      setPrintTarget(null);
    }, 80);
    return () => window.clearTimeout(timer);
  }, [printTarget]);

  const doSeal = async (row: SavedPaper) => {
    if (!window.confirm('Seal this paper? Once sealed it is locked and hidden from you until the administrator releases it.')) return;
    setSavingId(row.id);
    const result = await sealPaper(row.id);
    setSavingId(null);
    if (result.error) { onToast(result.error); return; }
    reload();
    onToast('Paper sealed and submitted to the Principal.');
  };

  const doRelease = async (row: SavedPaper) => {
    setSavingId(row.id);
    const result = await releasePaper(row.id);
    setSavingId(null);
    if (result.error) { onToast(result.error); return; }
    reload();
    onToast('Paper released back to the vault.');
  };

  const doDelete = async (row: SavedPaper) => {
    if (!window.confirm('Remove this paper from the vault permanently?')) return;
    setSavingId(row.id);
    const result = await deletePaper(row.id);
    setSavingId(null);
    if (result.error) { onToast(result.error); return; }
    reload();
    onToast('Paper removed from the vault.');
  };

  const doSaveEdit = async (row: SavedPaper, next: Paper) => {
    setSavingId(row.id);
    const result = await updatePaper(row.id, next);
    setSavingId(null);
    if (result.error) { onToast(result.error); return; }
    setEditingId(null);
    reload();
    onToast('Paper updated.');
  };



  if (loading) return <p className="qp-empty">Opening the vault…</p>;
  if (error) return <p className="qp-notice">{error}</p>;

  return (
    <div className="qp-saved">
      <div className="qp-saved-head">
        <span>{papers.length} paper{papers.length === 1 ? '' : 's'} in the vault</span>
        {isAdmin && (
          <button className="ghost-button" type="button" onClick={() => setShowAudit((current) => !current)}>
            <ScrollText size={15} /> {showAudit ? 'Hide audit log' : 'Audit log'}
          </button>
        )}
      </div>

      {showAudit && isAdmin && <AuditLog />}

      {papers.length === 0 ? (
        <p className="qp-empty">No papers saved yet. Generate one on the Generator tab, then save it here.</p>
      ) : papers.map((row) => {
        const mine = row.created_by === profile?.id;
        const canEdit = (isAdmin || (mine && row.status !== 'sealed'));
        const canSee = isAdmin || (mine && row.status !== 'sealed');
        return (
          <article className={`qp-saved-card status-${row.status}`} key={row.id}>
            <header className="qp-saved-card-head">
              <div>
                <strong>{row.title}</strong>
                <span>{[row.subject, row.class_name, row.time_allowed, row.total_marks].filter(Boolean).join(' · ')}</span>
                <small>By {row.created_by_name || 'Staff'} ({row.created_by_role}) · updated {new Date(row.updated_at).toLocaleDateString()}</small>
              </div>
              <span className={`qp-status pill-${row.status}`}>
                {row.status === 'sealed' && <Lock size={13} />}
                {row.status === 'draft' && <Pencil size={13} />}
                {row.status === 'released' && <LockOpen size={13} />}
                {STATUS_LABEL[row.status]}
              </span>
            </header>

            {!canSee ? (
              <p className="qp-sealed-note"><Lock size={14} /> Sealed — Submitted to Admin. The questions are locked and hidden until the administrator releases this paper.</p>
            ) : editingId === row.id ? (
              <InlinePaperEditor paper={savedToPaper(row)} onDone={(next) => void doSaveEdit(row, next)} onCancel={() => setEditingId(null)} />
            ) : (
              <PaperView paper={savedToPaper(row)} showKey={isAdmin || row.status !== 'sealed'} />
            )}

            <footer className="qp-saved-card-actions">
              {canCheck && (
                <button className="ghost-button pc-launch" type="button" onClick={() => onCheckWithAi?.({ paperId: row.id, nonce: Date.now() })} title="Open the School Assistant in Paper Checking Mode with this paper pre-selected">
                  <Sparkles size={15} /> Check with AI
                </button>
              )}
              {canEdit && editingId !== row.id && (
                <button className="ghost-button" type="button" onClick={() => setEditingId(row.id)}><Pencil size={15} /> Edit</button>
              )}
              {canSee && (
                <button className="ghost-button" type="button" onClick={() => setPrintTarget({ row, kind: 'paper' })}><Printer size={15} /> Print paper</button>
              )}
              {canSee && (
                <button className="ghost-button" type="button" onClick={() => setPrintTarget({ row, kind: 'key' })}><FileText size={15} /> Print answer key</button>
              )}
              {row.status === 'draft' && roleSeals && (
                <button className="primary-button" type="button" onClick={() => void doSeal(row)} disabled={savingId === row.id}>
                  <Lock size={15} /> Submit &amp; Seal to Principal
                </button>
              )}
              {row.status === 'released' && roleSeals && (
                <button className="ghost-button" type="button" onClick={() => void doSeal(row)} disabled={savingId === row.id}>
                  <Lock size={15} /> Seal again
                </button>
              )}
              {isAdmin && row.status === 'sealed' && (
                <button className="primary-button" type="button" onClick={() => void doRelease(row)} disabled={savingId === row.id}>
                  <LockOpen size={15} /> Release / Unlock
                </button>
              )}
              {isAdmin && (
                <button className="ghost-button qp-danger" type="button" onClick={() => void doDelete(row)} disabled={savingId === row.id}>
                  <Trash2 size={15} /> Remove
                </button>
              )}
            </footer>
          </article>
        );
      })}
    </div>
  );
}

function PaperView({ paper, showKey }: { paper: Paper; showKey: boolean }) {
  return (
    <div className="qp-paper-view">
      {paper.instructions.length > 0 && (
        <ul className="qp-instructions">{paper.instructions.map((line) => <li key={line}>{line}</li>)}</ul>
      )}
      {paper.sections.map((section) => (
        <section className="qp-section" key={section.heading}>
          <h4>{section.heading}</h4>
          {section.instructions && <p className="qp-section-note">{section.instructions}</p>}
          <ol>
            {section.questions.map((question, index) => (
              <li key={`${question.question}-${index}`}>
                <span className="qp-question">{question.question}{question.marks && <em> [{question.marks}]</em>}</span>
                {question.options.length > 0 && (
                  <ul className="qp-options">{question.options.map((option, index) => <li key={`${index}-${option}`}>{stripOptionLabel(option)}</li>)}</ul>
                )}
              </li>
            ))}
          </ol>
        </section>
      ))}
      {showKey && (
        <section className="qp-section qp-key">
          <h4><FileText size={15} /> Answer key</h4>
          {paper.sections.map((section) => (
            <div key={section.heading}>
              <p className="qp-section-note">{section.heading}</p>
              <ol>{section.questions.map((question, index) => <li key={`${question.answer}-${index}`}>{question.answer || '—'}</li>)}</ol>
            </div>
          ))}
        </section>
      )}
    </div>
  );
}

function AuditLog() {
  const [entries, setEntries] = useState<PaperAuditEntry[]>([]);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    let active = true;
    void fetchPaperAudit().then((result) => {
      if (!active) return;
      setEntries(result.entries);
      setError(result.error);
    });
    return () => { active = false; };
  }, []);
  if (error) return <p className="qp-notice">{error}</p>;
  if (entries.length === 0) return <p className="qp-empty">No vault activity recorded yet.</p>;
  return (
    <div className="qp-audit">
      <div className="assistant-table-wrap">
        <table className="assistant-table">
          <thead><tr><th>When</th><th>Action</th><th>Detail</th><th>By</th></tr></thead>
          <tbody>
            {entries.map((entry) => (
              <tr key={entry.id}>
                <td>{new Date(entry.created_at).toLocaleString()}</td>
                <td><span className={`qp-status pill-audit action-${entry.action}`}>{entry.action}</span></td>
                <td>{entry.detail}</td>
                <td>{entry.actor_name} ({entry.actor_role})</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// The module shell
// ---------------------------------------------------------------------------

export function QuestionPaperModule({ onToast, onCheckWithAi }: { onToast: Toast; onCheckWithAi?: (request: { paperId: string; nonce: number }) => void }) {
  const { profile } = useAuth();
  const [tab, setTab] = useState<'generator' | 'saved'>('generator');
  const [papers, setPapers] = useState<SavedPaper[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const reload = () => {
    if (!profile) return;
    setLoading(true);
    void fetchSavedPapers(profile.role as UserRole, profile.id).then((result) => {
      setPapers(result.papers);
      setError(result.error);
      setLoading(false);
    });
  };

  useEffect(() => { reload(); /* eslint-disable-next-line react-hooks/exhaustive-deps */ }, [profile?.id]);

  return (
    <div className="page module-page qp-module">
      <div className="module-heading">
        <div>
          <span className="eyebrow">Paper Vault — Confidential</span>
          <h1>Question Paper Generator</h1>
          <p>Generate structured A4 question papers with an answer key, save them in the confidential vault, seal them for the Principal, and print with a watermarked footer.</p>
        </div>
      </div>

      <div className="qp-tabs">
        <button className={`qp-tab ${tab === 'generator' ? 'active' : ''}`} type="button" onClick={() => setTab('generator')}><Sparkles size={15} /> Generator</button>
        <button className={`qp-tab ${tab === 'saved' ? 'active' : ''}`} type="button" onClick={() => setTab('saved')}><ScrollText size={15} /> Saved Papers</button>
      </div>

      {tab === 'generator'
        ? <GeneratorTab onToast={onToast} onSaved={() => { reload(); setTab('saved'); }} />
        : <SavedPapersTab papers={papers} onToast={onToast} reload={reload} loading={loading} error={error} onCheckWithAi={onCheckWithAi} />}
    </div>
  );
}
