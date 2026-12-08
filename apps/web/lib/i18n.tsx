'use client';

import { applyAppFont } from './theme';

import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';

export type Locale = 'bn' | 'en';

const en = {
  brand: { tagline: 'Talk freely. Meet beautifully.' },
  nav: { features: 'Features', security: 'Security', meetings: 'Meetings', signIn: 'Sign in', getStarted: 'Get started', openApp: 'Open Talkie' },
  hero: {
    badge: 'End-to-end encrypted',
    title1: 'Every conversation,',
    title2: 'beautifully private.',
    subtitle: 'Chats, calls and meetings. Private by default.',
    primary: 'Start for free',
    secondary: 'Join a meeting',
  },
  features: {
    heading: 'Everything in one app',
    chat: { title: 'Messaging' },
    groups: { title: 'Groups' },
    calls: { title: 'Voice & video calls' },
    meet: { title: 'Meetings' },
    status: { title: 'Status' },
    devices: { title: 'Phone and web' },
  },
  security: {
    heading: 'Private by design',
    points: ['Encrypted chats and calls', 'No passwords to leak', 'You choose who sees you'],
  },
  android: { download: 'Download for Android', title: 'Talkie for Android', button: 'Download the app', },
  cta: { title: 'Ready when you are.', button: 'Create my account' },
  footer: { rights: 'All rights reserved.', privacy: 'Privacy', terms: 'Terms' },
  auth: {
    welcome: 'Welcome to Talkie',
    emailTitle: 'Sign in or create an account',
    emailLabel: 'Email address',
    emailPlaceholder: 'you@example.com',
    continue: 'Continue',
    codeTitle: 'Check your email',
    codeLabel: 'Verification code',
    changeEmail: 'Change email',
    resend: 'Send a new code',
    resendIn: 'Send a new code in {s}s',
    verifying: 'Checking…',
    attemptsLeft: '{n} attempts left',
    profileTitle: 'Create your profile',
    nameLabel: 'Your name',
    namePlaceholder: 'e.g. Nahin Intesher',
    usernameLabel: 'Username',
    usernameChecking: 'Checking…',
    usernameAvailable: 'Available',
    usernameTaken: 'Already taken',
    usernameReserved: 'Not available',
    create: 'Create account',
    back: 'Back',
    successTitle: 'You are all set!',
  },
  app: {
    chats: 'Chats',
    calls: 'Calls',
    meet: 'Meet',
    status: 'Status',
    settings: 'Settings',
    search: 'Search or start a new chat',
    newChat: 'New chat',
    emptyChatsTitle: 'Your conversations will appear here',
    emptyPaneTitle: 'Talkie for the web',
    comingSoon: 'Arriving in the next update',
    signOut: 'Sign out',
    loading: 'Loading…',
  },
  settings: {
    title: 'Settings',
    profile: 'Profile',
    privacy: 'Privacy',
    devices: 'Linked devices',
    appearance: 'Language & theme',
    language: 'Language',
    theme: 'Theme',
    light: 'Light',
    dark: 'Dark',
    system: 'System',
    about: 'About',
    aboutPlaceholder: 'Hey there! I am using Talkie.',
    save: 'Save changes',
    saved: 'Saved',
    lastSeen: 'Last seen',
    online: 'Online',
    profilePhoto: 'Profile photo',
    aboutPrivacy: 'About',
    statusPrivacy: 'Status',
    groupsAdd: 'Who can add me to groups',
    readReceipts: 'Read receipts',
    everyone: 'Everyone',
    contacts: 'My contacts',
    nobody: 'Nobody',
    thisDevice: 'This device',
    lastActive: 'Last active',
    signOutDevice: 'Sign out',
  },
  errors: {
    generic: 'Something went wrong. Please try again.',
    network: 'You seem to be offline. Check your connection.',
  },
};

type Dictionary = typeof en;

const bn: Dictionary = {
  brand: { tagline: 'মন খুলে কথা বলুন। সুন্দরভাবে মিটিং করুন।' },
  nav: { features: 'ফিচার', security: 'নিরাপত্তা', meetings: 'মিটিং', signIn: 'সাইন ইন', getStarted: 'শুরু করুন', openApp: 'Talkie খুলুন' },
  hero: {
    badge: 'এন্ড-টু-এন্ড এনক্রিপ্টেড',
    title1: 'প্রতিটি কথোপকথন,',
    title2: 'সম্পূর্ণ গোপন।',
    subtitle: 'চ্যাট, কল আর মিটিং। সবসময় গোপন।',
    primary: 'বিনামূল্যে শুরু করুন',
    secondary: 'মিটিংয়ে যোগ দিন',
  },
  features: {
    heading: 'সব এক অ্যাপে',
    chat: { title: 'মেসেজিং' },
    groups: { title: 'গ্রুপ' },
    calls: { title: 'ভয়েস ও ভিডিও কল' },
    meet: { title: 'মিটিং' },
    status: { title: 'স্ট্যাটাস' },
    devices: { title: 'ফোন ও ওয়েব' },
  },
  security: {
    heading: 'শুরু থেকেই গোপনীয়',
    points: ['এনক্রিপ্টেড চ্যাট ও কল', 'ফাঁস হওয়ার মতো পাসওয়ার্ড নেই', 'কে দেখবে, আপনি ঠিক করেন'],
  },
  android: { download: 'Android অ্যাপ ডাউনলোড', title: 'Android-এর জন্য Talkie', button: 'অ্যাপ ডাউনলোড করুন', },
  cta: { title: 'আপনি প্রস্তুত হলেই শুরু।', button: 'অ্যাকাউন্ট তৈরি করুন' },
  footer: { rights: 'সর্বস্বত্ব সংরক্ষিত।', privacy: 'গোপনীয়তা', terms: 'শর্তাবলি' },
  auth: {
    welcome: 'Talkie-তে স্বাগতম',
    emailTitle: 'সাইন ইন বা নতুন অ্যাকাউন্ট',
    emailLabel: 'ইমেইল ঠিকানা',
    emailPlaceholder: 'you@example.com',
    continue: 'এগিয়ে যান',
    codeTitle: 'আপনার ইমেইল দেখুন',
    codeLabel: 'ভেরিফিকেশন কোড',
    changeEmail: 'ইমেইল বদলান',
    resend: 'নতুন কোড পাঠান',
    resendIn: '{s} সেকেন্ড পর নতুন কোড',
    verifying: 'যাচাই হচ্ছে…',
    attemptsLeft: 'আর {n} বার চেষ্টা করা যাবে',
    profileTitle: 'আপনার প্রোফাইল তৈরি করুন',
    nameLabel: 'আপনার নাম',
    namePlaceholder: 'যেমন: নাহিন ইনতেশার',
    usernameLabel: 'ইউজারনেম',
    usernameChecking: 'দেখা হচ্ছে…',
    usernameAvailable: 'পাওয়া যাচ্ছে',
    usernameTaken: 'আগেই নেওয়া হয়েছে',
    usernameReserved: 'ব্যবহার করা যাবে না',
    create: 'অ্যাকাউন্ট তৈরি করুন',
    back: 'পেছনে',
    successTitle: 'সব ঠিকঠাক!',
  },
  app: {
    chats: 'চ্যাট',
    calls: 'কল',
    meet: 'মিট',
    status: 'স্ট্যাটাস',
    settings: 'সেটিংস',
    search: 'খুঁজুন বা নতুন চ্যাট শুরু করুন',
    newChat: 'নতুন চ্যাট',
    emptyChatsTitle: 'আপনার কথোপকথন এখানে দেখা যাবে',
    emptyPaneTitle: 'ওয়েবে Talkie',
    comingSoon: 'পরের আপডেটে আসছে',
    signOut: 'সাইন আউট',
    loading: 'লোড হচ্ছে…',
  },
  settings: {
    title: 'সেটিংস',
    profile: 'প্রোফাইল',
    privacy: 'গোপনীয়তা',
    devices: 'লিংক করা ডিভাইস',
    appearance: 'ভাষা ও থিম',
    language: 'ভাষা',
    theme: 'থিম',
    light: 'লাইট',
    dark: 'ডার্ক',
    system: 'সিস্টেম',
    about: 'অ্যাবাউট',
    aboutPlaceholder: 'হ্যালো! আমি Talkie ব্যবহার করছি।',
    save: 'সংরক্ষণ করুন',
    saved: 'সংরক্ষিত',
    lastSeen: 'লাস্ট সিন',
    online: 'অনলাইন',
    profilePhoto: 'প্রোফাইল ছবি',
    aboutPrivacy: 'অ্যাবাউট',
    statusPrivacy: 'স্ট্যাটাস',
    groupsAdd: 'কে আমাকে গ্রুপে যোগ করতে পারবে',
    readReceipts: 'রিড রিসিপ্ট',
    everyone: 'সবাই',
    contacts: 'আমার কন্টাক্ট',
    nobody: 'কেউ না',
    thisDevice: 'এই ডিভাইস',
    lastActive: 'সর্বশেষ সক্রিয়',
    signOutDevice: 'সাইন আউট',
  },
  errors: {
    generic: 'কিছু একটা সমস্যা হয়েছে। আবার চেষ্টা করুন।',
    network: 'আপনি অফলাইনে আছেন মনে হচ্ছে। সংযোগ দেখুন।',
  },
};

const dictionaries: Record<Locale, Dictionary> = { en, bn };

interface I18n {
  locale: Locale;
  t: Dictionary;
  setLocale: (locale: Locale) => void;
  /** Replaces {name} placeholders and localizes digits. */
  format: (template: string, values: Record<string, string | number>) => string;
  digits: (value: string | number) => string;
}

const Context = createContext<I18n | null>(null);
const STORAGE_KEY = 'talkie.locale';
const BN_DIGITS = '০১২৩৪৫৬৭৮৯';

export function I18nProvider({ children, initial }: { children: ReactNode; initial: Locale }) {
  const [locale, setLocaleState] = useState<Locale>(initial);

  useEffect(() => {
    document.documentElement.lang = locale;
  }, [locale]);

  const setLocale = useCallback((next: Locale) => {
    setLocaleState(next);
    applyAppFont(next);
    try {
      localStorage.setItem(STORAGE_KEY, next);
    } catch {}
    document.cookie = `talkie_locale=${next}; path=/; max-age=31536000; samesite=lax`;
  }, []);

  const value = useMemo<I18n>(() => {
    const digits = (value: string | number) =>
      locale === 'bn' ? String(value).replace(/\d/g, (d) => BN_DIGITS[Number(d)]!) : String(value);
    return {
      locale,
      t: dictionaries[locale],
      setLocale,
      digits,
      format: (template, values) => template.replace(/\{(\w+)\}/g, (_, key: string) => digits(values[key] ?? '')),
    };
  }, [locale, setLocale]);

  return <Context.Provider value={value}>{children}</Context.Provider>;
}

export function useI18n(): I18n {
  const value = useContext(Context);
  if (!value) throw new Error('useI18n must be used inside I18nProvider');
  return value;
}
