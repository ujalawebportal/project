import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  BookOpenCheck, FileText, Loader as Loader2, Printer, Save, ScanLine, Sparkles, Trash2, Upload, X,
} from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { useClassSections } from '@/lib/classSections';
import { SchoolLogo } from '@/components/SchoolLogo';
import { usePrintSheet } from '@/lib/usePrintSheet';
import { SCHOOL_NAME } from '@/lib/noticeText';
import { prepareImageFile } from '@/lib/paperImage';
import {
  TERM_LABELS, deleteTermSyllabus, extractChaptersFromIndex, fetchTermSyllabi,
  saveTermSyllabus, splitAcrossTerms, type TermKey, type TermSyllabus,
} from '@/lib/termSyllabus';

type Draft = {
  className: string;
  subjectName: string;
  sourceNote: string;
  terms: Record<TermKey, string[]>;
};

const emptyDraft = (): Draft => ({
  className: '',
  subjectName: '',
  sourceNote: '',
  terms: { first: [], second: [], final: [] },
});

const readChapter = (value: string): string[] =>
  value
    .split('\n')
    .map((line) => line.replace(/^\s*(?:chapter|unit|ch\.?)\s*\d+\s*[:.\-–]?\s*/i, '').replace(/^\s*\d+[\).:]?\s+/, '').trim())
    .filter(Boolean);

// Term-Wise Syllabus generator: the office photographs a book's index page, the School
// Assistant's OCR reads the chapters, they are split across the three terms (editable
// before saving), and the saved syllabus shows read-only to teachers and families.
export function TermSyllabusTab({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const { classes } = useClassSections();
  const canManage = profile?.role === 'admin' || profile?.role === 'office_assistant';

  const [syllabi, setSyllabi] = useState<TermSyllabus[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [draft, setDraft] = useState<Draft>(emptyDraft);
  const [pasted, setPasted] = useState('');
  const [preview, setPreview] = useState<string | null>(null);
  const [imagePayload, setImagePayload] = useState<{ mimeType: string; base64: string } | undefined>(undefined);
  const [extracting, setExtracting] = useState(false);
  const [saving, setSaving] = useState(false);
  const [moving, setMoving] = useState<{ term: TermKey; index: number } | null>(null);
  const [filterClass, setFilterClass] = useState('');
  const [printing, setPrinting] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    const { syllabi: rows, error: loadError } = await fetchTermSyllabi();
    setSyllabi(rows);
    setError(loadError);
    setLoading(false);
  }, []);

  useEffect(() => { void load(); }, [load]);

  const pickImage = async (file: File | undefined | null) => {
    if (!file) return;
    const result = await prepareImageFile(file);
    if ('error' in result) { onToast(result.error); return; }
    setPreview(result.image.preview);
    setImagePayload({ mimeType: result.image.mimeType, base64: result.image.base64 });
  };

  const extract = async () => {
    if (!pasted.trim() && !imagePayload) { onToast('Upload the index photo or paste the chapter list first.'); return; }
    setExtracting(true);
    const outcome = await extractChaptersFromIndex({
      image: imagePayload,
      pastedList: pasted,
      role: profile?.role ?? 'admin',
    });
    setExtracting(false);
    if (outcome.status === 'error') { onToast(outcome.message); return; }
    setDraft((current) => ({ ...current, terms: splitAcrossTerms(outcome.chapters) }));
    onToast(`${outcome.chapters.length} chapters read — check the term split, then save.`);
  };

  const save = async () => {
    if (!draft.className) { onToast('Choose the class.'); return; }
    if (!draft.subjectName.trim()) { onToast('Enter the subject.'); return; }
    const count = draft.terms.first.length + draft.terms.second.length + draft.terms.final.length;
    if (count === 0) { onToast('Generate or type the chapters first.'); return; }
    setSaving(true);
    const { error: saveError } = await saveTermSyllabus({
      className: draft.className,
      subjectName: draft.subjectName.trim(),
      terms: draft.terms,
      sourceNote: draft.sourceNote.trim(),
    });
    setSaving(false);
    if (saveError) { onToast(saveError); return; }
    onToast(`Term-wise syllabus saved for ${draft.className} · ${draft.subjectName.trim()}.`);
    setDraft(emptyDraft());
    setPasted('');
    setPreview(null);
    setImagePayload(undefined);
    void load();
  };

  const remove = async (row: TermSyllabus) => {
    if (!window.confirm(`Delete the ${row.class_name} · ${row.subject_name} term syllabus?`)) return;
    const { error: deleteError } = await deleteTermSyllabus(row.id);
    if (deleteError) { onToast(deleteError); return; }
    onToast('Term syllabus deleted.');
    void load();
  };

  const moveChapter = (target: TermKey) => {
    if (!moving) return;
    setDraft((current) => {
      const chapter = current.terms[moving.term][moving.index];
      if (chapter === undefined) return current;
      const terms: Record<TermKey, string[]> = { first: [...current.terms.first], second: [...current.terms.second], final: [...current.terms.final] };
      terms[moving.term] = terms[moving.term].filter((_, index) => index !== moving.index);
      terms[target] = [...terms[target], chapter];
      return { ...current, terms };
    });
    setMoving(null);
  };

  const filtered = filterClass ? syllabi.filter((row) => row.class_name === filterClass) : syllabi;

  const printContent = useMemo(() => {
    if (filtered.length === 0) return null;
    return (
      <div className="print-sheet">
        <div className="print-sheet-header">
          <SchoolLogo alt="SchoolDesk" />
          <div>
            <h1>{SCHOOL_NAME}</h1>
            <p>Term-Wise Syllabus{filterClass ? ` — ${filterClass}` : ' — All Classes'}</p>
          </div>
        </div>
        <div className="print-sheet-meta">
          <div><strong>Report date:</strong> {new Date().toISOString().slice(0, 10)}</div>
          <div><strong>Subjects listed:</strong> {filtered.length}</div>
        </div>
        {filtered.map((row) => (
          <div key={row.id}>
            <h2 className="print-sheet-h2">{row.class_name} · {row.subject_name}{row.source_note ? ` — ${row.source_note}` : ''}</h2>
            <table className="print-sheet-table">
              <thead><tr><th>1st Term</th><th>2nd Term</th><th>Final Term</th></tr></thead>
              <tbody>
                <tr>
                  <td>{row.terms.first.map((chapter, index) => <div key={index}>{index + 1}. {chapter}</div>)}</td>
                  <td>{row.terms.second.map((chapter, index) => <div key={index}>{index + 1}. {chapter}</div>)}</td>
                  <td>{row.terms.final.map((chapter, index) => <div key={index}>{index + 1}. {chapter}</div>)}</td>
                </tr>
              </tbody>
            </table>
          </div>
        ))}
        <div className="print-sheet-signatures">
          <div>Prepared by (Office)</div>
          <div>Principal</div>
        </div>
      </div>
    );
  }, [filtered, filterClass]);

  const printSheet = usePrintSheet(printing, printContent);

  return (
    <div>
      {printSheet}
      {canManage && (
        <section className="panel diary-entry-panel">
          <div className="panel-header">
            <div>
              <span className="eyebrow"><Sparkles size={14} /> Generate from book index</span>
              <h2>Term-wise syllabus generator</h2>
              <p className="panel-subtitle">Upload the textbook's index page — the School Assistant reads the chapters and splits them across the three terms.</p>
            </div>
            <button className="secondary-button" onClick={() => { setPrinting(true); window.setTimeout(() => { window.print(); setPrinting(false); }, 150); }} disabled={filtered.length === 0}>
              <Printer size={16} /> Print Syllabus (A4)
            </button>
          </div>

          <div className="diary-entry-form">
            <label className="control-field">Class
              <select value={draft.className} onChange={(event) => setDraft((current) => ({ ...current, className: event.target.value }))}>
                <option value="">Choose class…</option>
                {classes.map((option) => <option key={option} value={option}>{option}</option>)}
              </select>
            </label>
            <label className="control-field">Subject
              <input value={draft.subjectName} onChange={(event) => setDraft((current) => ({ ...current, subjectName: event.target.value }))} placeholder="e.g. Mathematics" />
            </label>
            <label className="control-field">Book / source note (optional)
              <input value={draft.sourceNote} onChange={(event) => setDraft((current) => ({ ...current, sourceNote: event.target.value }))} placeholder="e.g. New Syllabus Mathematics, Oxford" />
            </label>
          </div>

          <div className="term-index-upload">
            <label className="secondary-button exercise-upload-label">
              <Upload size={15} /> {preview ? 'Replace index photo' : 'Upload index photo'}
              <input type="file" accept="image/*" hidden onChange={(event) => { void pickImage(event.target.files?.[0]); }} />
            </label>
            {preview && (
              <span className="term-index-preview">
                <img src={preview} alt="Book index" />
                <button type="button" className="close-button exercise-page-remove" onClick={() => { setPreview(null); setImagePayload(undefined); }} aria-label="Remove photo"><X size={12} /></button>
              </span>
            )}
          </div>

          <textarea
            className="diary-lesson-input"
            rows={4}
            value={pasted}
            onChange={(event) => setPasted(event.target.value)}
            placeholder="…or paste / type the chapter list here, one chapter per line. The photo alone is enough too."
          />

          <div className="exercise-actions">
            <button className="secondary-button" onClick={() => void extract()} disabled={extracting}>
              {extracting ? <Loader2 size={16} className="auth-spinner" /> : <ScanLine size={16} />}
              {extracting ? 'Reading the index…' : 'Read chapters with School Assistant'}
            </button>
            {draft.terms.first.length + draft.terms.second.length + draft.terms.final.length > 0 && (
              <button className="primary-button" onClick={() => void save()} disabled={saving}>
                {saving ? <Loader2 size={16} className="auth-spinner" /> : <Save size={16} />} Save term syllabus
              </button>
            )}
          </div>

          {(draft.terms.first.length + draft.terms.second.length + draft.terms.final.length > 0) && (
            <div className="term-split-grid">
              {(Object.keys(TERM_LABELS) as TermKey[]).map((term) => (
                <div key={term} className="term-split-column">
                  <strong>{TERM_LABELS[term]}</strong>
                  <ul>
                    {draft.terms[term].map((chapter, index) => (
                      <li key={`${term}-${index}`}>
                        <button
                          type="button"
                          className={`term-chapter-chip${moving?.term === term && moving.index === index ? ' picked' : ''}`}
                          onClick={() => setMoving(moving?.term === term && moving.index === index ? null : { term, index })}
                          title="Tap, then tap another term to move this chapter"
                        >
                          <FileText size={11} /> {chapter}
                        </button>
                      </li>
                    ))}
                    {draft.terms[term].length === 0 && <li className="muted">— empty —</li>}
                  </ul>
                  {moving && moving.term !== term && (
                    <button type="button" className="secondary-button" onClick={() => moveChapter(term)}>
                      Move here
                    </button>
                  )}
                </div>
              ))}
            </div>
          )}
          {moving && (
            <p className="muted"><BookOpenCheck size={12} /> Moving “{draft.terms[moving.term][moving.index]}” — tap the term that should hold it.</p>
          )}
        </section>
      )}

      <section className="panel">
        <div className="panel-header">
          <div>
            <span className="eyebrow"><BookOpenCheck size={14} /> Saved syllabi</span>
            <h2>Term-wise syllabus register</h2>
            <p className="panel-subtitle">
              {canManage
                ? 'Saved syllabi appear read-only on the Teacher Portal and the Student/Parent Portal for the matching class.'
                : 'The office publishes the term-wise chapter plan here for your class.'}
            </p>
          </div>
          <label className="control-field" style={{ maxWidth: '200px' }}>Class
            <select value={filterClass} onChange={(event) => setFilterClass(event.target.value)}>
              <option value="">All classes</option>
              {classes.map((option) => <option key={option} value={option}>{option}</option>)}
            </select>
          </label>
        </div>

        {loading && <p className="empty-state"><Loader2 size={16} className="auth-spinner" /> Loading syllabi…</p>}
        {error && <p className="dmc-warning">{error}</p>}
        {!loading && !error && filtered.length === 0 && (
          <p className="empty-state large">
            {canManage ? 'No term syllabi saved yet. Generate the first one above.' : 'No term syllabus has been published for this class yet.'}
          </p>
        )}

        <div className="term-saved-list">
          {filtered.map((row) => (
            <div key={row.id} className="term-saved-card">
              <div className="exercise-task-head">
                <div>
                  <strong>{row.class_name} · {row.subject_name}</strong>
                  {row.source_note && <span className="muted"> — {row.source_note}</span>}
                </div>
                {canManage && (
                  <button type="button" className="icon-button" title="Delete" onClick={() => void remove(row)}>
                    <Trash2 size={14} />
                  </button>
                )}
              </div>
              <div className="term-split-grid">
                {(Object.keys(TERM_LABELS) as TermKey[]).map((term) => (
                  <div key={term} className="term-split-column">
                    <strong>{TERM_LABELS[term]}</strong>
                    <ol>
                      {row.terms[term].map((chapter, index) => <li key={index}>{chapter}</li>)}
                      {row.terms[term].length === 0 && <li className="muted">—</li>}
                    </ol>
                  </div>
                ))}
              </div>
              <small className="muted">Saved by {row.created_by_name || 'the office'} · updated {row.updated_at.slice(0, 10)}</small>
            </div>
          ))}
        </div>
      </section>
    </div>
  );
}

// A compact read-only card for portals and dashboards: one class's syllabi, three terms.
// Pass no className to show every published syllabus (the teacher's reference view).
export function TermSyllabusReadOnly({ className }: { className: string | null | undefined }) {
  const [syllabi, setSyllabi] = useState<TermSyllabus[]>([]);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    let active = true;
    setLoading(true);
    void (async () => {
      const { syllabi: rows } = await fetchTermSyllabi();
      if (!active) return;
      setSyllabi(className
        ? rows.filter((row) => row.class_name.toLowerCase() === className.trim().toLowerCase())
        : rows);
      setLoading(false);
    })();
    return () => { active = false; };
  }, [className]);

  if (loading) return <p className="empty-state"><Loader2 size={16} className="auth-spinner" /> Loading the term syllabus…</p>;
  if (syllabi.length === 0) {
    return <p className="empty-state">{className
      ? 'The office has not published a term-wise syllabus for this class yet.'
      : 'No term-wise syllabus has been published yet.'}</p>;
  }

  return (
    <div className="term-saved-list">
      {syllabi.map((row) => (
        <div key={row.id} className="term-saved-card">
          <div className="exercise-task-head">
            <div>
              <strong>{row.subject_name}</strong>
              {row.source_note && <span className="muted"> — {row.source_note}</span>}
            </div>
          </div>
          <div className="term-split-grid">
            {(Object.keys(TERM_LABELS) as TermKey[]).map((term) => (
              <div key={term} className="term-split-column">
                <strong>{TERM_LABELS[term]}</strong>
                <ol>
                  {row.terms[term].map((chapter, index) => <li key={index}>{chapter}</li>)}
                  {row.terms[term].length === 0 && <li className="muted">—</li>}
                </ol>
              </div>
            ))}
          </div>
        </div>
      ))}
    </div>
  );
}
