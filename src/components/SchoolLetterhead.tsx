import type { CSSProperties, ReactNode } from 'react';
import { SchoolLogo } from '@/components/SchoolLogo';
import { SCHOOL_NAME, SCHOOL_NAME_UR } from '@/lib/noticeText';
import { useLetterheadSettings, type LetterheadFields } from '@/lib/letterheadSettings';
import { profileContactLine, profileRegistrationLine, useSchoolProfile } from '@/lib/schoolProfile';

type SchoolLetterheadProps = {
  // Dense sheets (report cards, roll number slips) pass 'compact' so the header takes
  // less vertical room and leaves the page to the table underneath.
  variant?: 'document' | 'compact';
  // Most documents print the school's own name, but a few replace it with the document
  // title, so the name is overridable.
  schoolName?: string;
  schoolNameUrdu?: string;
  // The document's own title — "Fee Challan", "Acknowledgment Receipt" — printed under
  // the school's details rather than replacing them.
  title?: string;
  // A document reference at the far right — a receipt number, a due date, a report
  // period. It sits past the authority logo, so the school's own details stay in the
  // middle of the page.
  badge?: ReactNode;
  // Sheets that call the printer as soon as the page is ready need to know the logo has
  // actually loaded, or the receipt comes out with an empty corner.
  onLogoReady?: () => void;
  className?: string;
  // The settings preview passes the fields being edited, so it draws the draft rather
  // than the last saved letterhead.
  draftFields?: LetterheadFields;
};

// For the few print sheets that draw their own header instead of SchoolLetterhead (the
// examination report sheets, the detailed marks certificate, the record report sheet):
// when the school has uploaded its own letterhead, the picture is drawn in place of the
// built-in header; when a colour sample is saved, the built-in header is recoloured.
export function PrintSheetHeader({ fallback, compact = false }: { fallback: ReactNode; compact?: boolean }) {
  const settings = useLetterheadSettings();
  if (settings.customized && settings.mode === 'uploaded' && settings.uploadedImage) {
    return (
      <div className={`print-sheet-letterhead${compact ? ' letterhead-compact' : ''}`}>
        <img src={settings.uploadedImage} alt="School letterhead" className="letterhead-uploaded-img" />
      </div>
    );
  }
  if (settings.customized && settings.mode === 'default') {
    return (
      <div className="print-letterhead-themed" style={{ '--lh-accent': settings.fields.accent } as CSSProperties}>
        {fallback}
      </div>
    );
  }
  return <>{fallback}</>;
}

// The official letterhead: the school logo on the left, the school's details in the middle
// and the registration authority's emblem on the right. Every printed document in the app
// uses this one component, so a change made once in School Settings appears on all of them.
//
// When the school has saved its own letterhead in Settings, that choice takes over here:
// an uploaded letterhead picture is drawn full-width in place of the built-in header, and a
// themed template recolours and rewords the built-in one.
export function SchoolLetterhead({
  variant = 'document',
  schoolName,
  schoolNameUrdu,
  title,
  badge,
  onLogoReady,
  className = '',
  draftFields,
}: SchoolLetterheadProps) {
  const profile = useSchoolProfile();
  const settings = useLetterheadSettings();
  const themed = settings.customized && settings.mode === 'default';
  const fields = draftFields ?? (themed ? settings.fields : null);

  // An uploaded letterhead replaces the whole built-in header. The document's own title
  // and reference badge still print, in a strip under the picture.
  if (settings.mode === 'uploaded' && settings.uploadedImage && !draftFields) {
    const uploadedClasses = [
      'letterhead',
      'letterhead-uploaded',
      variant === 'compact' ? 'letterhead-compact' : '',
      className,
    ].filter(Boolean).join(' ');
    return (
      <header className={uploadedClasses}>
        <img src={settings.uploadedImage} alt="School letterhead" className="letterhead-uploaded-img" onLoad={onLogoReady} />
        {title ? <p className="letterhead-title letterhead-title-below">{title}</p> : null}
        {badge ? <div className="letterhead-badge letterhead-badge-below">{badge}</div> : null}
      </header>
    );
  }

  const name = schoolName?.trim() || fields?.schoolName?.trim() || profile?.school_name?.trim() || SCHOOL_NAME;
  // A themed template's tagline takes the Urdu name's place under the school name; the
  // Urdu name still prints when the tagline is left blank.
  const tagline = fields?.tagline?.trim() ?? '';
  const urduName = tagline ? '' : schoolNameUrdu?.trim() || profile?.school_name_urdu?.trim() || SCHOOL_NAME_UR;
  const contact = fields?.contact?.trim() || profileContactLine(profile);
  const registration = profileRegistrationLine(profile);
  const authorityLogo = profile?.psra_logo_url?.trim() ?? '';

  const classes = [
    'letterhead',
    variant === 'compact' ? 'letterhead-compact' : '',
    badge ? 'letterhead-has-badge' : '',
    themed ? 'lh-themed' : '',
    className,
  ].filter(Boolean).join(' ');

  const themedStyle = (themed && fields
    ? { '--lh-accent': fields.accent }
    : undefined) as CSSProperties | undefined;

  return (
    <header className={classes} style={themedStyle}>
      <SchoolLogo alt="" className="letterhead-logo" onLoad={onLogoReady} />

      <div className="letterhead-copy">
        <h1 className="letterhead-name">{name}</h1>
        {tagline ? <p className="letterhead-tagline">{tagline}</p> : null}
        {urduName ? <p className="letterhead-urdu" dir="rtl">{urduName}</p> : null}
        {contact ? <p className="letterhead-contact">{contact}</p> : null}
        {registration ? <p className="letterhead-registration">{registration}</p> : null}
        {title ? <p className="letterhead-title">{title}</p> : null}
      </div>

      {authorityLogo ? (
        <div className="letterhead-authority">
          <img src={authorityLogo} alt="Registration authority" className="letterhead-authority-logo" />
          <span className="letterhead-authority-caption">Registered with PSRA</span>
        </div>
      ) : (
        <span className="letterhead-slot" aria-hidden="true" />
      )}

      {badge ? <div className="letterhead-badge">{badge}</div> : null}
    </header>
  );
}
