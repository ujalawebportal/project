import { useEffect, useRef, useState } from 'react';
import { Check, FileImage, ImagePlus, RotateCcw, Trash2 } from 'lucide-react';
import { SchoolLetterhead } from '@/components/SchoolLetterhead';
import {
  DEFAULT_LETTERHEAD_TEMPLATE,
  LETTERHEAD_TEMPLATES,
  letterheadImageTooLarge,
  saveLetterheadSettings,
  useLetterheadSettings,
  type LetterheadFields,
  type LetterheadMode,
  type LetterheadSettings,
  type LetterheadTemplateId,
} from '@/lib/letterheadSettings';

type Props = {
  onToast: (message: string) => void;
};

// The live preview at the top of the card draws exactly what prints: the chosen accent
// colour is fed down through the same CSS variable the printed header uses.
const previewFieldStyle = (fields: LetterheadFields): React.CSSProperties => ({
  '--lh-accent': fields.accent,
} as React.CSSProperties);

export function SchoolLetterheadCard({ onToast }: Props) {
  const saved = useLetterheadSettings();

  // A local working copy — the printed sheets keep reading the saved copy until Save.
  const [draft, setDraft] = useState<LetterheadSettings>(saved);
  const [saving, setSaving] = useState(false);
  const [uploadError, setUploadError] = useState('');
  const fileInput = useRef<HTMLInputElement | null>(null);

  useEffect(() => {
    setDraft(saved);
  }, [saved]);

  const dirty = JSON.stringify(draft) !== JSON.stringify(saved);

  const patchFields = (patch: Partial<LetterheadFields>) => {
    setDraft((current) => ({ ...current, fields: { ...current.fields, ...patch } }));
  };

  const chooseTemplate = (templateId: LetterheadTemplateId) => {
    const template = LETTERHEAD_TEMPLATES.find((item) => item.id === templateId);
    if (!template) return;
    // Picking a sample refills its wording, so the four samples always look as designed;
    // anything the school typed is re-typed on top of the sample afterwards.
    setDraft((current) => ({
      ...current,
      mode: 'default',
      templateId,
      fields: { ...template.fields },
    }));
  };

  const chooseMode = (mode: LetterheadMode) => {
    setDraft((current) => ({ ...current, mode }));
  };

  const handleUpload = async (file: File | undefined) => {
    if (!file) return;
    setUploadError('');
    if (!file.type.startsWith('image/')) {
      setUploadError('Choose a PNG or JPG picture of your letterhead.');
      return;
    }
    const bitmap = await createImageBitmap(file).catch(() => null);
    if (!bitmap) {
      setUploadError('That picture could not be read. Try another file.');
      return;
    }
    try {
      // Letterhead paper is wide and short; a 1600px-wide picture is plenty for A4 print.
      const scale = Math.min(1, 1600 / Math.max(bitmap.width, bitmap.height));
      const width = Math.max(1, Math.round(bitmap.width * scale));
      const height = Math.max(1, Math.round(bitmap.height * scale));
      const canvas = document.createElement('canvas');
      canvas.width = width;
      canvas.height = height;
      const context = canvas.getContext('2d');
      if (!context) {
        setUploadError('That picture could not be prepared. Try another file.');
        return;
      }
      context.drawImage(bitmap, 0, 0, width, height);
      const dataUrl = canvas.toDataURL('image/png');
      if (letterheadImageTooLarge(dataUrl)) {
        setUploadError('That picture is too large. Try a smaller one.');
        return;
      }
      setDraft((current) => ({ ...current, mode: 'uploaded', uploadedImage: dataUrl }));
    } finally {
      bitmap.close();
    }
  };

  const removeUpload = () => {
    setDraft((current) => ({
      ...current,
      uploadedImage: '',
      mode: 'default',
    }));
  };

  const save = async () => {
    setSaving(true);
    const result = saveLetterheadSettings({ ...draft, customized: true });
    setSaving(false);
    if (result.error) {
      onToast(result.error);
      return;
    }
    onToast('Letterhead saved — every printout now uses it');
  };

  const reset = () => {
    const template = LETTERHEAD_TEMPLATES.find((item) => item.id === DEFAULT_LETTERHEAD_TEMPLATE) ?? LETTERHEAD_TEMPLATES[0];
    const cleared: LetterheadSettings = {
      mode: 'default',
      templateId: DEFAULT_LETTERHEAD_TEMPLATE,
      fields: { ...template.fields },
      uploadedImage: '',
      customized: false,
    };
    const result = saveLetterheadSettings(cleared);
    if (result.error) {
      onToast(result.error);
      return;
    }
    setUploadError('');
    onToast('Letterhead reset to the school default');
  };

  const preview = (
    <div
      className={`letterhead-preview-paper${draft.mode === 'uploaded' && draft.uploadedImage ? ' letterhead-preview-uploaded' : ''}`}
      style={draft.mode === 'default' ? previewFieldStyle(draft.fields) : undefined}
    >
      {draft.mode === 'uploaded' && draft.uploadedImage ? (
        <img src={draft.uploadedImage} alt="School letterhead" />
      ) : (
        <SchoolLetterhead variant="document" draftFields={draft.fields} />
      )}
    </div>
  );

  return (
    <section className="panel letterhead-card">
      <div className="appearance-head">
        <span className="appearance-icon"><FileImage size={18} /></span>
        <div>
          <span className="eyebrow">School letterhead</span>
          <h2>School Letterhead</h2>
          <p>Choose what prints at the top of every certificate, receipt, challan and report. Saved on this device and applied to all A4 printouts.</p>
        </div>
      </div>

      <div className="letterhead-mode-row">
        <button type="button" className={`letterhead-mode-pill${draft.mode === 'default' ? ' on' : ''}`} onClick={() => chooseMode('default')}>
          Default Templates
        </button>
        <button type="button" className={`letterhead-mode-pill${draft.mode === 'uploaded' ? ' on' : ''}`} onClick={() => chooseMode('uploaded')}>
          Upload Letterhead
        </button>
      </div>

      {preview}

      {draft.mode === 'default' ? (
        <>
          <div className="letterhead-editor">
          <div className="letterhead-template-row">
            {LETTERHEAD_TEMPLATES.map((template) => (
              <button
                key={template.id}
                type="button"
                className={`letterhead-template-sample ${template.id}${draft.templateId === template.id ? ' chosen' : ''}`}
                onClick={() => chooseTemplate(template.id)}
                title={template.name}
              >
                <span className="letterhead-template-mini">
                  <strong style={{ color: template.fields.accent }}>{template.fields.schoolName}</strong>
                  <small style={{ color: template.fields.accent }}>{template.fields.tagline || 'Clean and simple'}</small>
                </span>
                <span className="letterhead-template-label">
                  {template.name}
                  {draft.templateId === template.id ? <Check size={12} /> : null}
                </span>
              </button>
            ))}
          </div>

          <div className="letterhead-field-grid">
            <label className="control-field">
              <span>School name</span>
              <input value={draft.fields.schoolName} onChange={(event) => patchFields({ schoolName: event.target.value })} placeholder="Ujala Public School" />
            </label>
            <label className="control-field">
              <span>Tagline / Address</span>
              <input value={draft.fields.tagline} onChange={(event) => patchFields({ tagline: event.target.value })} placeholder="Learn today, lead tomorrow" />
            </label>
            <label className="control-field">
              <span>Contact line</span>
              <input value={draft.fields.contact} onChange={(event) => patchFields({ contact: event.target.value })} placeholder="Phone: 0300-0000000" />
            </label>
            <label className="control-field letterhead-color-field">
              <span>Accent colour</span>
              <span className="letterhead-color-row">
                <input type="color" value={draft.fields.accent} onChange={(event) => patchFields({ accent: event.target.value })} />
                <input value={draft.fields.accent} onChange={(event) => patchFields({ accent: event.target.value })} placeholder="#1d4e79" />
              </span>
            </label>
          </div>
        </div>
          <div className="letterhead-actions">
            <button type="button" className="primary-button" disabled={!dirty || saving} onClick={() => void save()}>
              <Check size={16} /> Save
            </button>
            <button type="button" className="secondary-button" onClick={reset}>
              <RotateCcw size={15} /> Reset to Default
            </button>
            {dirty ? <small className="letterhead-dirty-note">Unsaved changes — the printouts still use the saved letterhead.</small> : null}
          </div>
        </>
      ) : (
        <div className="letterhead-upload-zone">
          <input ref={fileInput} type="file" accept="image/png,image/jpeg,image/webp" hidden onChange={(event) => void handleUpload(event.target.files?.[0])} />
          {draft.uploadedImage ? (
            <div className="letterhead-upload-current">
              <img src={draft.uploadedImage} alt="Uploaded letterhead" />
              <div className="letterhead-upload-current-actions">
                <button type="button" className="secondary-button" onClick={() => fileInput.current?.click()}>
                  <ImagePlus size={15} /> Replace image
                </button>
                <button type="button" className="secondary-button danger" onClick={removeUpload}>
                  <Trash2 size={15} /> Remove
                </button>
              </div>
            </div>
          ) : (
            <>
              <button type="button" className="letterhead-drop-tile" onClick={() => fileInput.current?.click()}>
                <ImagePlus size={22} />
                <strong>Upload letterhead image</strong>
                <small>PNG or JPG of your pre-printed letterhead paper. Replaceable anytime.</small>
              </button>
              {uploadError ? <p className="letterhead-upload-error">{uploadError}</p> : null}
            </>
          )}
          {draft.uploadedImage && uploadError ? <p className="letterhead-upload-error">{uploadError}</p> : null}
        </div>
      )}
    </section>
  );
}
