import { Check, Coffee, Moon, Palette, Sun } from 'lucide-react';

export type AccentId = 'teal' | 'olive' | 'navy' | 'emerald';
export type ThemeChoice = 'light' | 'dark' | 'espresso';

const THEMES: { id: ThemeChoice; name: string; description: string; swatch: string; icon: typeof Sun }[] = [
  { id: 'light', name: 'Light', description: 'The bright, everyday workspace.', swatch: '#f7fbff', icon: Sun },
  { id: 'dark', name: 'Dark', description: 'The calm night workspace.', swatch: '#0f172a', icon: Moon },
  { id: 'espresso', name: 'Ujala Espresso', description: 'Smoked glass with warm amber light.', swatch: '#e87a3e', icon: Coffee },
];

export function AppearanceCard({ theme, onThemeChange, accent, onAccentChange }: { theme: ThemeChoice; onThemeChange: (next: ThemeChoice) => void; accent: AccentId; onAccentChange: (next: AccentId) => void }) {
  return (
    <section className="panel appearance-card">
      <div className="appearance-head">
        <span className="appearance-icon"><Palette size={18} /></span>
        <div>
          <span className="eyebrow">Appearance</span>
          <h2>Make SchoolDesk yours</h2>
          <p>Choices are saved on this device and apply everywhere instantly.</p>
        </div>
      </div>
      <div className="appearance-row">
        <div className="appearance-row-copy">
          <strong>Theme</strong>
          <span>Pick the mood of the whole workspace.</span>
        </div>
      </div>
      <div className="appearance-swatches">
        {THEMES.map((option) => (
          <button key={option.id} type="button" className={`appearance-swatch${theme === option.id ? ' on' : ''}`} onClick={() => onThemeChange(option.id)}>
            <span className="appearance-swatch-dot" style={{ background: option.swatch }}><Check size={11} style={{ visibility: theme === option.id ? 'visible' : 'hidden' }} /></span>
            <span className="flex flex-col items-start leading-tight">
              <span className="flex items-center gap-1.5">{option.name}{option.id !== 'light' && option.id !== 'dark' ? <option.icon size={12} /> : null}</span>
              <small className="opacity-70">{option.description}</small>
            </span>
          </button>
        ))}
      </div>
      <div className="appearance-row">
        <div className="appearance-row-copy">
          <strong>Accent palette</strong>
          <span>Buttons, highlights and the active tab all follow this colour.</span>
        </div>
      </div>
      <div className="appearance-swatches">
        {ACCENTS.map((option) => (
          <button key={option.id} type="button" className={`appearance-swatch${accent === option.id ? ' on' : ''}`} onClick={() => onAccentChange(option.id)}>
            <span className="appearance-swatch-dot" style={{ background: option.swatch }}>{accent === option.id && <Check size={11} />}</span>
            <span>{option.name}</span>
          </button>
        ))}
      </div>
    </section>
  );
}

const ACCENTS: { id: AccentId; name: string; swatch: string }[] = [
  { id: 'teal', name: 'SchoolDesk Teal', swatch: '#3da4c5' },
  { id: 'olive', name: 'Forest Olive & Gold', swatch: '#9cb054' },
  { id: 'navy', name: 'Royal Navy', swatch: '#3b5f92' },
  { id: 'emerald', name: 'Emerald', swatch: '#2f9e68' },
];
