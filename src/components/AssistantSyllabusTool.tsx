import { useRef, useState } from 'react';
import { BookOpenCheck, FileText, Loader as Loader2, Save, ScanLine, Upload, X } from 'lucide-react';
import { prepareImageFile } from '@/lib/paperImage';
import {
  extractChaptersFromIndex,
  saveTermSyllabus,
  splitAcrossTerms,
  TERM_LABELS,
  type TermKey,
} from '@/lib/termSyllabus';
import { useAuth } from '@/lib/auth';
import { useClassSections } from '@/lib/classSections';

type Toast = (message: string) => void;

// The assistant's syllabus generator: attach a book's index page (or paste the chapters),
// the School Assistant reads them, the three terms are split automatically — editable
// before saving — and the syllabus is published to School Booklist & Syllabus, where
// teachers and families read it.
export function SyllabusTool({ onToast, initialImage }: { onToast: Toast; initialImage?: { mimeType: string; base64: string; preview?: string } | null }) {
  const { profile } = useAuth();
  const { classes } = useClassSections();

  const [className, setClassName] = useState(classes[0] ?? '');
  const [subjectName, setSubjectName] = useState('');
  const [sourceNote, setSourceNote] = useState('');
  const [pasted, setPasted] = useState('');
  const [image, setImage] = useState<{ mimeType: string; base64: string; preview?: string } | null>(initialImage ?? null);
  const [previewing, setPreviewing] = useState(false);
  const [extracting, setExtracting] = useState(false);
  const [saving, setSaving] = useState(false);
  const [chapters, setChapters] = useState<string[]>([]);
  // Once a chapter is moved by hand the edited split takes over from the even split.
  const [termsOverride, setTermsOverride] = useState<Record<TermKey, string[]> | null>(null);
  const [moving, setMoving] = useState<{ term: TermKey; index: number } | null>(null);
  const fileRef = useRef<HTMLInputElement | null>(null);

  const pickImage = async (file: File | undefined) => {
    if (!file) return;
    setPreviewing(true);
    const result = await prepareImageFile(file);
    setPreviewing(false);
    if ('error' in result) { onToast(result.error); return; }
    setImage({ mimeType: result.image.mimeType, base64: result.image.base64, preview: result.image.preview });
  };

  const extract = async () => {
    if (!image && !pasted.trim()) { onToast('Attach the index photo or paste the chapter list first.'); return; }
    setExtracting(true);
    const outcome = await extractChaptersFromIndex({
      image: image ? { mimeType: image.mimeType, base64: image.base64 } : undefined,
      pastedList: pasted,
      role: profile?.role ?? 'admin',
    });
    setExtracting(false);
    if (outcome.status === 'error') { onToast(outcome.message); return; }
    setChapters(outcome.chapters);
    setTermsOverride(null);
    setMoving(null);
    onToast(`${outcome.chapters.length} chapters read — check the term split, then save.`);
  };

  const terms = splitAcrossTerms(chapters);
  const shownTerms = termsOverride ?? terms;

  const moveChapter = (target: TermKey) => {
    if (!moving) return;
    const source = shownTerms[moving.term];
    const chapter = source?.[moving.index];
    if (chapter === undefined) { setMoving(null); return; }
    const next: Record<TermKey, string[]> = {
      first: [...shownTerms.first], second: [...shownTerms.second], final: [...shownTerms.final],
    };
    next[moving.term] = next[moving.term].filter((_, index) => index !== moving.index);
    next[target] = [...next[target], chapter];
    setTermsOverride(next);
    setMoving(null);
  };

  const save = async () => {
    if (!className) { onToast('Choose the class.'); return; }
    if (!subjectName.trim()) { onToast('Enter the subject.'); return; }
    const count = shownTerms.first.length + shownTerms.second.length + shownTerms.final.length;
    if (count === 0) { onToast('Generate or type the chapters first.'); return; }
    setSaving(true);
    const { error } = await saveTermSyllabus({
      className,
      subjectName: subjectName.trim(),
      terms: shownTerms,
      sourceNote: sourceNote.trim(),
    });
    setSaving(false);
    if (error) { onToast(error); return; }
    onToast(`Term syllabus saved for ${className} · ${subjectName.trim()} — visible to teachers and parents.`);
    setSubjectName('');
    setSourceNote('');
    setPasted('');
    setImage(null);
    setChapters([]);
    setTermsOverride(null);
    setMoving(null);
  };

  const total = shownTerms.first.length + shownTerms.second.length + shownTerms.final.length;

  return (
    <div className="assistant-tool">
      <p className="assistant-note">
        The generated plan is saved straight into <strong>School Booklist &amp; Syllabus</strong>, where teachers and
        families see it for the matching class.
      </p>

      <div className="assistant-field-row">
        <label className="assistant-field">
          <span>Class</span>
          <select value={className} onChange={(event) => setClassName(event.target.value)}>
            {(classes.length > 0 ? classes : [className]).filter(Boolean).map((option) => <option key={option} value={option}>{option}</option>)}
          </select>
        </label>
        <label className="assistant-field">
          <span>Subject</span>
          <input dir="auto" value={subjectName} placeholder="e.g. Mathematics" onChange={(event) => setSubjectName(event.target.value)} />
        </label>
        <label className="assistant-field">
          <span>Book / source (optional)</span>
          <input dir="auto" value={sourceNote} placeholder="e.g. New Syllabus Mathematics, Oxford" onChange={(event) => setSourceNote(event.target.value)} />
        </label>
      </div>

      <div className="assistant-field-row">
        <input
          ref={fileRef}
          type="file"
          accept="image/*"
          capture="environment"
          className="assistant-file-input"
          onChange={(event) => { void pickImage(event.target.files?.[0]); event.target.value = ''; }}
        />
        <button className="ghost-button" type="button" onClick={() => fileRef.current?.click()} disabled={previewing || extracting}>
          {previewing ? <Loader2 size={15} className="assistant-spin" /> : <Upload size={15} />}
          {image ? 'Change index photo' : 'Attach index photo'}
        </button>
        {image?.preview && (
          <span className="term-index-preview">
            <img src={image.preview} alt="Book index" />
            <button type="button" className="close-button" onClick={() => setImage(null)} aria-label="Remove photo"><X size={12} /></button>
          </span>
        )}
      </div>

      <label className="assistant-field">
        <span>…or paste the chapter list, one per line (optional)</span>
        <textarea dir="auto" rows={4} value={pasted} onChange={(event) => setPasted(event.target.value)} />
      </label>

      <div className="assistant-tool-actions">
        <button className="primary-button" type="button" onClick={() => void extract()} disabled={extracting || previewing}>
          {extracting ? <Loader2 size={16} className="assistant-spin" /> : <ScanLine size={16} />}
          {extracting ? 'Reading the index…' : 'Read chapters'}
        </button>
        {total > 0 && (
          <button className="primary-button" type="button" onClick={() => void save()} disabled={saving}>
            {saving ? <Loader2 size={16} className="assistant-spin" /> : <Save size={16} />} Save syllabus
          </button>
        )}
      </div>

      {total > 0 && (
        <div className="term-split-grid">
          {(Object.keys(TERM_LABELS) as TermKey[]).map((term) => (
            <div key={term} className="term-split-column">
              <strong>{TERM_LABELS[term]}</strong>
              <ul>
                {shownTerms[term].map((chapter, index) => (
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
                {shownTerms[term].length === 0 && <li className="muted">— empty —</li>}
              </ul>
              {moving && moving.term !== term && (
                <button type="button" className="secondary-button" onClick={() => moveChapter(term)}>Move here</button>
              )}
            </div>
          ))}
        </div>
      )}
      {moving && shownTerms[moving.term]?.[moving.index] !== undefined && (
        <p className="assistant-note"><BookOpenCheck size={12} /> Moving “{shownTerms[moving.term][moving.index]}” — tap the term that should hold it.</p>
      )}
    </div>
  );
}
