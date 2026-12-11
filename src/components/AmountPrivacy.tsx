import { Eye, EyeOff } from 'lucide-react';
import { useAmountsVisible } from '@/lib/amountPrivacy';

// The master eye button. Lives in the top bar and on every money-heavy toolbar so the
// reveal is always one click from the figures it protects.
export function PrivacyEyeButton({ title = 'Show or hide amounts' }: { title?: string }) {
  const [shown, toggle] = useAmountsVisible();
  const label = shown ? 'Hide amounts' : 'Show amounts';
  return (
    <button
      type="button"
      className={`privacy-eye-btn${shown ? ' shown' : ''}`}
      onClick={toggle}
      title={label}
      aria-label={label}
      aria-pressed={shown}
    >
      {shown ? <Eye size={16} /> : <EyeOff size={16} />}
    </button>
  );
}

// Wraps a count or figure that should follow the same privacy toggle as money.
export const PrivateValue = PrivacyAmount;

// Wraps a monetary value. The real text always occupies the layout (invisible while
// masked) so toggling never shifts neighbouring content, and the dots sit centered
// over it.
export function PrivacyAmount({ value, className }: { value: string; className?: string }) {
  const [shown] = useAmountsVisible();
  return (
    <span className={`amount-privacy${shown ? ' shown' : ''}${className ? ` ${className}` : ''}`}>
      <span className="amount-privacy-value">{value}</span>
      <span className="amount-privacy-mask" aria-hidden="true">******</span>
    </span>
  );
}

export const Money = PrivacyAmount;
