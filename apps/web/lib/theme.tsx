'use client';

import { createContext, useCallback, useContext, useEffect, useState, type ReactNode } from 'react';

export type ThemeChoice = 'light' | 'dark' | 'system';
const STORAGE_KEY = 'talkie.theme';
export const appFonts = {
  en: { quicksand: 'Quicksand', inter: 'Inter', roboto: 'Roboto', 'work-sans': 'Work Sans', 'source-sans': 'Source Sans 3' },
  bn: { baloo: 'Baloo Da 2', hind: 'Hind Siliguri', 'noto-sans-bn': 'Noto Sans Bengali', 'noto-serif-bn': 'Noto Serif Bengali', anek: 'Anek Bangla' },
} as const;

export function getAppFont(language: 'bn' | 'en') {
  try {
    const saved = localStorage.getItem(`talkie.font.${language}`) ?? '';
    return Object.hasOwn(appFonts[language], saved) ? saved : 'system';
  } catch { return 'system'; }
}

export function applyAppFont(language: 'bn' | 'en') {
  const font = getAppFont(language);
  if (font === 'system') document.documentElement.style.removeProperty('--app-font');
  else document.documentElement.style.setProperty('--app-font', `var(--font-${font})`);
}

export function setAppFont(language: 'bn' | 'en', font: string) {
  if (font !== 'system' && !Object.hasOwn(appFonts[language], font)) return;
  try { localStorage.setItem(`talkie.font.${language}`, font); } catch {}
  applyAppFont(language);
}

/** Runs before React hydrates so the first paint already has the right theme (no flash). */
export const themeScript = `(() => { try {
  var c = localStorage.getItem('${STORAGE_KEY}') || 'system';
  var dark = c === 'dark' || (c === 'system' && matchMedia('(prefers-color-scheme: dark)').matches);
  document.documentElement.dataset.theme = dark ? 'dark' : 'light';
  var language = document.documentElement.lang === 'bn' ? 'bn' : 'en';
  var font = localStorage.getItem('talkie.font.' + language);
  if (font && /^[a-z-]+$/.test(font)) document.documentElement.style.setProperty('--app-font', 'var(--font-' + font + ', system-ui)');
} catch (e) { document.documentElement.dataset.theme = 'light'; } })();`;

interface Theme {
  choice: ThemeChoice;
  resolved: 'light' | 'dark';
  setChoice: (choice: ThemeChoice) => void;
}

const Context = createContext<Theme | null>(null);

const systemDark = () => typeof window !== 'undefined' && window.matchMedia('(prefers-color-scheme: dark)').matches;

export function ThemeProvider({ children }: { children: ReactNode }) {
  const [choice, setChoiceState] = useState<ThemeChoice>('system');
  const [resolved, setResolved] = useState<'light' | 'dark'>('light');

  useEffect(() => {
    let stored: ThemeChoice = 'system';
    try {
      stored = (localStorage.getItem(STORAGE_KEY) as ThemeChoice) || 'system';
    } catch {}
    setChoiceState(stored);
  }, []);

  useEffect(() => {
    const apply = () => {
      const next = choice === 'system' ? (systemDark() ? 'dark' : 'light') : choice;
      document.documentElement.dataset.theme = next;
      setResolved(next);
    };
    apply();
    if (choice !== 'system') return;
    const media = window.matchMedia('(prefers-color-scheme: dark)');
    media.addEventListener('change', apply);
    return () => media.removeEventListener('change', apply);
  }, [choice]);

  const setChoice = useCallback((next: ThemeChoice) => {
    setChoiceState(next);
    try {
      localStorage.setItem(STORAGE_KEY, next);
    } catch {}
  }, []);

  return <Context.Provider value={{ choice, resolved, setChoice }}>{children}</Context.Provider>;
}

export function useTheme(): Theme {
  const value = useContext(Context);
  if (!value) throw new Error('useTheme must be used inside ThemeProvider');
  return value;
}
