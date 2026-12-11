import { useEffect, useState } from 'react';

// Money amounts across the portal start hidden so a passing observer cannot read
// balances off the screen. The choice is remembered per device and mirrored onto the
// document root as data-amounts-visible, which print sheets and dark styles read.
const STORAGE_KEY = 'schooldesk_amounts_visible';

type Listener = () => void;
const listeners = new Set<Listener>();

const readStored = (): boolean => {
  try { return window.localStorage.getItem(STORAGE_KEY) === 'visible'; } catch { return false; }
};

let visible = readStored();

export const amountsVisible = (): boolean => visible;

export const setAmountsVisible = (next: boolean) => {
  visible = next;
  try { window.localStorage.setItem(STORAGE_KEY, next ? 'visible' : 'hidden'); } catch { /* private mode */ }
  document.documentElement.setAttribute('data-amounts-visible', next ? 'true' : 'false');
  listeners.forEach((listener) => listener());
};

// Seed the attribute once so the very first paint already matches the stored choice.
document.documentElement.setAttribute('data-amounts-visible', visible ? 'true' : 'false');

export function useAmountsVisible(): [boolean, () => void] {
  const [shown, setShown] = useState(visible);
  useEffect(() => {
    const listener = () => setShown(visible);
    listeners.add(listener);
    return () => { listeners.delete(listener); };
  }, []);
  return [shown, () => setAmountsVisible(!visible)];
}
