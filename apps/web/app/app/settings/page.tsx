'use client';

import { useEffect, useState, type ReactNode } from 'react';
import { motion } from 'motion/react';
import clsx from 'clsx';
import { ArrowLeft, Bell, Camera, ChevronRight, CircleDashed, Clock, Globe, Info, Laptop, Loader2, LogOut, Monitor, Moon, Palette, Shield, Smartphone, Sun, Trash2, User, Users, Wifi } from 'lucide-react';
import { uploadPhoto } from '@/lib/chat/media';
import { historyApprovalCode, historyTransferCode, transferHistory, recoverHistory, pinStatus, restoreWithPin, setupPin, unlockPin, RecoveryKeyNeeded, type PinStatus } from '@/lib/chat/history';
import { ready, newRecoveryCode } from '@talkie/e2ee';
import { refreshRestoredHistory } from '@/lib/chat/engine';
import { about as aboutRule, displayName as displayNameRule, type DeviceInfo, type PrivacyAudience, type PrivacyKey } from '@talkie/contracts';
import { Avatar, Button, Segmented, Switch, TextField } from '@/components/ui/primitives';
import { Dialog } from '@/components/ui/overlay';
import { useToast } from '@/components/ui/toast';
import { api, ApiError } from '@/lib/api';
import { useI18n } from '@/lib/i18n';
import { useSession } from '@/lib/session';
import { appFonts, getAppFont, setAppFont, useTheme } from '@/lib/theme';
import { registerWebPush } from '@/lib/push';
import { ChatThemePicker } from '@/components/chat/chat-theme';
import { loadNotificationPreferences, notificationDefaults, saveNotificationPreferences, type NotificationPreferences } from '@/lib/notification-preferences';

type Section = 'profile' | 'privacy' | 'devices' | 'appearance' | 'notifications';

export default function SettingsPage() {
  const { t, locale } = useI18n();
  const [section, setSection] = useState<Section>('profile');
  // Phones show the list first and one section at a time; wider screens show both side by side.
  const [opened, setOpened] = useState(false);
  useEffect(() => {
    if (new URLSearchParams(window.location.search).get('section') === 'devices') {
      setSection('devices');
      setOpened(true);
    }
    const close = () => setOpened(false);
    window.addEventListener('popstate', close);
    return () => window.removeEventListener('popstate', close);
  }, []);
  const open = (id: Section) => {
    setSection(id);
    if (!opened && window.matchMedia('(max-width: 767px)').matches) {
      window.history.pushState({ settings: id }, '');
      setOpened(true);
    }
  };
  const back = () => {
    if (window.history.state?.settings) window.history.back();
    else setOpened(false);
  };
  const { user } = useSession();
  // Each section's icon on its own colour, as in the phone app.
  const sections: Array<{ id: Section; label: string; icon: typeof User; tone: string }> = [
    { id: 'profile', label: t.settings.profile, icon: User, tone: 'bg-[#3b82f6]' },
    { id: 'privacy', label: t.settings.privacy, icon: Shield, tone: 'bg-[#10b981]' },
    { id: 'devices', label: t.settings.devices, icon: Laptop, tone: 'bg-[#14b8a6]' },
    { id: 'appearance', label: t.settings.appearance, icon: Palette, tone: 'bg-[#8b5cf6]' },
    { id: 'notifications', label: locale === 'bn' ? 'নোটিফিকেশন' : 'Notifications', icon: Bell, tone: 'bg-[#b45309]' },
  ];
  return (
    <div className="flex h-full flex-col md:flex-row">
      <aside className={clsx('flex-1 overflow-y-auto bg-surface md:w-[300px] md:flex-none md:border-r md:border-border', opened && 'hidden md:block')}>
        <h1 className="flex h-[4.25rem] items-center px-5 pt-2 text-2xl font-extrabold tracking-tight">{t.settings.title}</h1>
        {user && (
          <button
            onClick={() => open('profile')}
            className="mx-3 mt-2 mb-3 flex w-[calc(100%-1.5rem)] items-center gap-3.5 rounded-2xl border border-border bg-bg/40 p-3.5 text-left transition-colors hover:bg-surface-2"
          >
            <Avatar name={user.displayName} src={user.avatarUrl} size={52} />
            <span className="min-w-0 flex-1">
              <span className="block truncate font-bold">{user.displayName}</span>
              <span className="block truncate text-sm text-subtle">@{user.username}</span>
            </span>
          </button>
        )}
        <nav className="flex flex-col gap-1 px-3 pb-3" aria-label={t.settings.title}>
          {sections.map((item) => (
            <button
              key={item.id}
              onClick={() => open(item.id)}
              aria-current={section === item.id ? 'page' : undefined}
              className={clsx(
                'relative flex min-w-0 items-center gap-3 rounded-2xl px-3 py-3.5 text-left text-[0.97rem] font-semibold transition-colors md:px-4 md:py-3 md:text-[0.95rem]',
                section === item.id ? 'text-text md:text-brand' : 'text-text hover:bg-surface-2 md:text-muted md:hover:text-text',
              )}
            >
              {section === item.id && <motion.span layoutId="settings-active" className="absolute inset-0 hidden rounded-2xl bg-brand-soft md:block" />}
              <span className={clsx('relative inline-flex size-8 shrink-0 items-center justify-center rounded-[0.6rem] text-white', item.tone)}>
                <item.icon className="size-[1.05rem]" aria-hidden />
              </span>
              <span className="relative min-w-0 flex-1 truncate">{item.label}</span>
              <ChevronRight className="relative size-4 shrink-0 text-subtle md:hidden" aria-hidden />
            </button>
          ))}
        </nav>
      </aside>
      <main className={clsx('scrollbar-thin flex-1 overflow-y-auto', !opened && 'hidden md:block')}>
        <div className="sticky top-0 z-10 flex h-16 items-center gap-2 border-b border-border bg-surface/90 px-2 backdrop-blur md:hidden">
          <button type="button" onClick={back} aria-label={t.settings.title} className="inline-flex size-10 items-center justify-center rounded-full text-text transition-colors hover:bg-surface-2">
            <ArrowLeft className="size-5" aria-hidden />
          </button>
          <h2 className="truncate text-xl font-extrabold tracking-tight">{sections.find((item) => item.id === section)?.label}</h2>
        </div>
        <motion.div key={section} initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} className="mx-auto max-w-2xl px-4 py-5 sm:px-8 md:py-8">
          {section === 'profile' && <ProfileSection />}
          {section === 'privacy' && <PrivacySection />}
          {section === 'devices' && (
            <div className="space-y-6">
              <HistorySection />
              <DevicesSection />
            </div>
          )}
          {section === 'appearance' && <AppearanceSection />}
          {section === 'notifications' && <NotificationSection />}
        </motion.div>
      </main>
    </div>
  );
}

function Panel({ title, description, children }: { title: string; description?: string; children: ReactNode }) {
  return (
    <section className="rounded-3xl border border-border bg-surface p-6 shadow-soft">
      <h2 className="text-lg font-bold">{title}</h2>
      {description && <p className="mt-1 text-sm text-muted">{description}</p>}
      <div className="mt-5">{children}</div>
    </section>
  );
}

function ProfileSection() {
  const { t } = useI18n();
  const { user, updateUser } = useSession();
  const toast = useToast();
  const [name, setName] = useState(user?.displayName ?? '');
  const [about, setAbout] = useState(user?.about ?? '');
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [photoBusy, setPhotoBusy] = useState(false);
  const { locale } = useI18n();
  if (!user) return null;
  const dirty = name.trim() !== user.displayName || about.trim() !== user.about;

  const save = async () => {
    const parsedName = displayNameRule.safeParse(name);
    const parsedAbout = aboutRule.safeParse(about);
    if (!parsedName.success) return setError(parsedName.error.issues[0]?.message ?? null);
    if (!parsedAbout.success) return setError(parsedAbout.error.issues[0]?.message ?? null);
    setSaving(true);
    setError(null);
    try {
      const { profile } = await api<{ profile: { displayName: string; about: string } }>('/users/me', { method: 'PATCH', body: { displayName: parsedName.data, about: parsedAbout.data } });
      updateUser({ displayName: profile.displayName, about: profile.about });
      toast(t.settings.saved, 'success');
    } catch (err) {
      setError(err instanceof ApiError ? err.message : t.errors.generic);
    } finally {
      setSaving(false);
    }
  };

  return (
    <div className="space-y-6">
      <div className="flex items-center gap-5">
        <label className="group relative cursor-pointer rounded-full focus-within:ring-1 focus-within:ring-[var(--ring-field)]" aria-label={locale === 'bn' ? 'প্রোফাইল ছবি বদলান' : 'Change profile photo'}>
          <Avatar name={name || user.displayName} src={user.avatarUrl} size={88} className="shadow-card ring-4 ring-surface" />
          <span className="absolute inset-0 flex items-center justify-center rounded-full bg-black/45 text-white opacity-0 transition-opacity group-hover:opacity-100">
            {photoBusy ? <Loader2 className="size-6 animate-spin" /> : <Camera className="size-6" />}
          </span>
          {photoBusy && <span className="absolute inset-0 flex items-center justify-center rounded-full bg-black/45 text-white"><Loader2 className="size-6 animate-spin" /></span>}
          <input
            type="file"
            accept="image/jpeg,image/png,image/webp,image/heic"
            className="sr-only"
            onChange={async (event) => {
              const file = event.target.files?.[0];
              event.target.value = '';
              if (!file) return;
              setPhotoBusy(true);
              try {
                const mediaId = await uploadPhoto(file, 'avatar');
                const { avatarUrl } = await api<{ avatarUrl: string }>('/users/me/avatar', { method: 'PUT', body: { mediaId } });
                updateUser({ avatarUrl });
                toast(t.settings.saved, 'success');
              } catch (err) {
                toast(err instanceof ApiError ? err.message : t.errors.generic, 'error');
              } finally {
                setPhotoBusy(false);
              }
            }}
          />
        </label>
        <div className="min-w-0">
          <p className="truncate text-xl font-extrabold">{user.displayName}</p>
          <p className="truncate text-muted">@{user.username}</p>
          <p className="truncate text-sm text-subtle">{user.email}</p>
        </div>
      </div>
      <Panel title={t.settings.profile}>
        <div className="space-y-5">
          <TextField label={t.auth.nameLabel} value={name} maxLength={64} onChange={(e) => setName(e.target.value)} />
          <TextField label={t.settings.about} value={about} maxLength={140} placeholder={t.settings.aboutPlaceholder} onChange={(e) => setAbout(e.target.value)} hint={`${about.length}/140`} />
          {error && <p role="alert" className="text-sm font-medium text-danger">{error}</p>}
          <div className="flex justify-end">
            <Button onClick={() => void save()} loading={saving} disabled={!dirty}>
              {t.settings.save}
            </Button>
          </div>
        </div>
      </Panel>
    </div>
  );
}

function PrivacySection() {
  const { t, locale } = useI18n();
  const toast = useToast();
  const [privacy, setPrivacy] = useState<Record<PrivacyKey, PrivacyAudience> | null>(null);
  const [readReceipts, setReadReceipts] = useState(true);

  useEffect(() => {
    api<{ privacy: Record<PrivacyKey, PrivacyAudience>; readReceipts: boolean }>('/users/me')
      .then((data) => {
        setPrivacy(data.privacy);
        setReadReceipts(data.readReceipts);
      })
      .catch(() => toast(t.errors.generic, 'error'));
  }, [t.errors.generic, toast]);

  const update = async (body: object, revert: () => void) => {
    try {
      await api('/users/me/privacy', { method: 'PUT', body });
      toast(t.settings.saved, 'success');
    } catch {
      revert();
      toast(t.errors.generic, 'error');
    }
  };

  const rows: Array<{ key: PrivacyKey; label: string; icon: typeof Clock }> = [
    { key: 'last_seen', label: t.settings.lastSeen, icon: Clock },
    { key: 'online', label: t.settings.online, icon: Wifi },
    { key: 'profile_photo', label: t.settings.profilePhoto, icon: Camera },
    { key: 'about', label: t.settings.aboutPrivacy, icon: Info },
    { key: 'status', label: t.settings.statusPrivacy, icon: CircleDashed },
    { key: 'groups_add', label: t.settings.groupsAdd, icon: Users },
  ];
  const audiences: Array<{ value: PrivacyAudience; label: string }> = [
    { value: 'everyone', label: t.settings.everyone },
    { value: 'contacts', label: t.settings.contacts },
    { value: 'nobody', label: t.settings.nobody },
  ];

  if (!privacy) return <Skeleton rows={6} />;
  return (
    <div className="space-y-6">
      <Panel title={t.settings.privacy} description={locale === 'bn' ? 'আপনার প্রোফাইল, উপস্থিতি ও স্ট্যাটাস কারা দেখতে পাবেন তা বেছে নিন।' : 'Choose who can see your profile, activity, and status.'}>
        <ul className="divide-y divide-border">
          {rows.map((row) => (
            <li key={row.key} className="flex flex-col gap-3 py-4 first:pt-0 last:pb-0 sm:flex-row sm:items-center sm:justify-between">
              <span className="flex min-w-0 items-center gap-3 font-semibold">
                <span className="grid size-9 shrink-0 place-items-center rounded-xl bg-brand-soft text-brand"><row.icon className="size-4" aria-hidden /></span>
                {row.label}
              </span>
              <Segmented
                label={row.label}
                value={privacy[row.key]}
                options={audiences}
                onChange={(audience) => {
                  const previous = privacy[row.key];
                  setPrivacy({ ...privacy, [row.key]: audience });
                  void update({ settings: [{ key: row.key, audience }] }, () => setPrivacy((p) => (p ? { ...p, [row.key]: previous } : p)));
                }}
              />
            </li>
          ))}
        </ul>
      </Panel>
      <Panel title={t.settings.readReceipts}>
        <div className="flex items-center justify-between">
          <span className="font-semibold">{t.settings.readReceipts}</span>
          <Switch
            checked={readReceipts}
            label={t.settings.readReceipts}
            onChange={(value) => {
              setReadReceipts(value);
              void update({ readReceipts: value }, () => setReadReceipts(!value));
            }}
          />
        </div>
      </Panel>
    </div>
  );
}

function DevicesSection() {
  const { t, locale } = useI18n();
  const { signOut } = useSession();
  const toast = useToast();
  const [devices, setDevices] = useState<DeviceInfo[] | null>(null);
  const [confirming, setConfirming] = useState<DeviceInfo | null>(null);
  const [checking, setChecking] = useState(false);
  const [missingBackup, setMissingBackup] = useState(false);
  const [removing, setRemoving] = useState(false);

  const load = () => api<{ devices: DeviceInfo[] }>('/auth/devices').then((data) => setDevices(data.devices)).catch(() => toast(t.errors.generic, 'error'));
  useEffect(() => {
    void load();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const openConfirmation = async (device: DeviceInfo) => {
    setChecking(true);
    setConfirming(device);
    const backup = await api<{ complete: boolean }>('/chat/history/backup').catch(() => null);
    setMissingBackup(!backup?.complete);
    setChecking(false);
  };

  const remove = async (device: DeviceInfo) => {
    setRemoving(true);
    try {
      if (device.current) { await signOut(); return; }
      await api(`/auth/devices/${device.id}`, { method: 'DELETE' });
      setDevices((list) => list?.filter((d) => d.id !== device.id) ?? null);
      setConfirming(null);
    } catch {
      toast(t.errors.generic, 'error');
    } finally {
      setRemoving(false);
    }
  };

  const when = (iso: string) => new Intl.DateTimeFormat(locale === 'bn' ? 'bn-BD' : 'en-GB', { dateStyle: 'medium', timeStyle: 'short' }).format(new Date(iso));

  if (!devices) return <Skeleton rows={3} />;
  return (
    <Panel title={t.settings.devices} description={locale === 'bn' ? 'একসঙ্গে সর্বোচ্চ তিনটি ডিভাইস সক্রিয় থাকবে।' : 'Up to three devices can stay signed in.'}>
      <ul className="space-y-3">
        {devices.map((device) => {
          const Icon = device.platform === 'web' || device.platform === 'desktop' ? Monitor : Smartphone;
          return (
            <li key={device.id} className={clsx('grid grid-cols-[auto_minmax(0,1fr)] items-start gap-3 rounded-2xl border p-3.5 sm:grid-cols-[auto_minmax(0,1fr)_auto] sm:items-center sm:p-4', device.current ? 'border-brand/30 bg-brand-soft/30' : 'border-border bg-surface-2/50')}>
              <span className={clsx('inline-flex size-12 items-center justify-center rounded-2xl', device.current ? 'bg-brand-soft text-brand' : 'bg-surface-2 text-muted')}>
                <Icon className="size-6" aria-hidden />
              </span>
              <div className="min-w-0 flex-1">
                <div className="flex flex-wrap items-center gap-1.5">
                  <p className="min-w-0 truncate font-semibold">{device.name}</p>
                  {device.current && <span className="rounded-full bg-success-soft px-2 py-0.5 text-xs font-bold text-success">{t.settings.thisDevice}</span>}
                </div>
                <p className="text-sm text-subtle">{device.platform === 'web' ? 'Web' : device.platform === 'android' ? 'Android' : device.platform === 'ios' ? 'iOS' : 'Desktop'} · {t.settings.lastActive} {when(device.lastActiveAt)}</p>
                <p className="text-sm text-subtle">{locale === 'bn' ? 'সংযুক্ত' : 'Linked'} {when(device.createdAt)}</p>
              </div>
              <Button size="sm" variant="ghost" disabled={checking || removing} onClick={() => void openConfirmation(device)} leading={device.current ? <LogOut className="size-4" aria-hidden /> : <Trash2 className="size-4" aria-hidden />} className="col-start-2 justify-self-start hover:!bg-danger-soft hover:!text-danger sm:col-start-3">
                {t.settings.signOutDevice}
              </Button>
            </li>
          );
        })}
      </ul>
      <Dialog open={!!confirming} onClose={() => { if (!removing) setConfirming(null); }} title={t.settings.signOutDevice}>
        <div className="space-y-4 px-5 pb-5">
          <p className="break-words font-semibold">{confirming?.name}</p>
          {!checking && missingBackup && <p className="rounded-xl bg-surface-2 p-3 text-sm text-muted">{locale === 'bn' ? 'পুরোনো চ্যাটের ব্যাকআপ অসম্পূর্ণ হতে পারে।' : 'Some chats may still need this device. Check your backup first.'}</p>}
          <Button block variant="danger" loading={checking || removing} onClick={() => { if (confirming && !checking && !removing) void remove(confirming); }}>{t.settings.signOutDevice}</Button>
        </div>
      </Dialog>
    </Panel>
  );
}

function PinField({ label, value, onChange, autoFocus }: { label: string; value: string; onChange: (value: string) => void; autoFocus?: boolean }) {
  return (
    <TextField
      label={label}
      type="password"
      inputMode="numeric"
      autoComplete="off"
      maxLength={6}
      autoFocus={autoFocus}
      value={value}
      onChange={(event) => onChange(event.target.value.replace(/\D/g, '').slice(0, 6))}
      className="text-center text-2xl tracking-[0.6em]"
    />
  );
}

/** Chat backup with a 6-digit PIN: set it on the first device, restore with it anywhere. */
function BackupPin({ onChanged }: { onChanged: () => void }) {
  const { t, locale } = useI18n();
  const toast = useToast();
  const text = (bn: string, en: string) => (locale === 'bn' ? bn : en);
  const [status, setStatus] = useState<PinStatus | null>(null);
  const [failed, setFailed] = useState(false);
  const [mode, setMode] = useState<'set' | 'change' | 'restore' | null>(null);
  const [oldPin, setOldPin] = useState('');
  const [pin, setPin] = useState('');
  const [confirm, setConfirm] = useState('');
  const [recoveryKey, setRecoveryKey] = useState('');
  const [needKey, setNeedKey] = useState(false);
  const [busy, setBusy] = useState(false);
  const load = () => pinStatus().then((next) => { setStatus(next); setFailed(false); }).catch(() => setFailed(true));
  useEffect(() => { void load(); }, []);
  const reset = () => { setMode(null); setOldPin(''); setPin(''); setConfirm(''); setRecoveryKey(''); setNeedKey(false); };
  const errorText = (error: unknown) => {
    if (error instanceof ApiError) {
      const left = error.details?.attemptsLeft;
      if (error.code === 'bad_request' && typeof left === 'number' && left > 0) return text(`PIN ভুল। আর ${left} বার চেষ্টা করা যাবে।`, `Wrong PIN. ${left} tries left.`);
      if (error.message.includes('first signed-in device')) return text('যে ডিভাইসে প্রথম সাইন ইন করেছিলেন, সেখান থেকে PIN সেট করুন।', 'Set the PIN on the device you signed in with first.');
      return error.message;
    }
    if (error instanceof Error && error.message.includes('does not match')) return text('রিকভারি কী মিলছে না।', 'That recovery key doesn’t match.');
    return t.errors.generic;
  };
  const submit = async () => {
    if (pin.length !== 6 || (mode !== 'restore' && pin !== confirm) || (mode === 'change' && oldPin.length !== 6)) {
      toast(mode !== 'restore' && pin !== confirm ? text('দুটি PIN মিলছে না', 'The PINs don’t match') : text('৬ সংখ্যার PIN দিন', 'Enter 6 digits'), 'error');
      return;
    }
    setBusy(true);
    try {
      if (mode === 'restore') {
        const { restored } = await restoreWithPin(pin);
        await refreshRestoredHistory();
        toast(restored.added ? text(`${restored.added}টি বার্তা ফিরেছে`, `${restored.added} messages restored`) : text('চ্যাট ব্যাকআপ চালু আছে', 'Chat backup is on'));
      } else {
        const current = mode === 'change' ? await unlockPin(oldPin) : needKey ? recoveryKey.trim() : undefined;
        await setupPin(pin, current);
        toast(text('PIN সেট হয়েছে। চ্যাট ব্যাকআপ চালু আছে।', 'PIN saved. Chat backup is on.'));
      }
      reset();
      onChanged();
      await load();
    } catch (error) {
      if (error instanceof RecoveryKeyNeeded) setNeedKey(true);
      else toast(errorText(error), 'error');
    } finally {
      setBusy(false);
    }
  };
  if (!status) {
    return failed
      ? <Button variant="ghost" onClick={() => void load()}>{text('আবার চেষ্টা করুন', 'Try again')}</Button>
      : <Loader2 className="size-5 animate-spin text-muted" aria-hidden />;
  }
  if (!mode) {
    return (
      <div className="flex flex-wrap gap-2">
        {!status.isSet && <Button onClick={() => status.canManage ? setMode('set') : toast(text('যে ডিভাইসে প্রথম সাইন ইন করেছিলেন, সেখান থেকে PIN সেট করুন।', 'Set the PIN on the device you signed in with first.'), 'error')}>{text('ব্যাকআপ PIN সেট করুন', 'Set a backup PIN')}</Button>}
        {status.isSet && <Button onClick={() => setMode('restore')}>{text('PIN দিয়ে চ্যাট ফিরিয়ে আনুন', 'Restore chats with PIN')}</Button>}
        {status.isSet && status.canManage && <Button variant="ghost" onClick={() => setMode('change')}>{text('PIN বদলান', 'Change PIN')}</Button>}
      </div>
    );
  }
  return (
    <form className="max-w-xs space-y-3" onSubmit={(event) => { event.preventDefault(); if (!busy) void submit(); }}>
      {mode === 'change' && <PinField label={text('বর্তমান PIN', 'Current PIN')} value={oldPin} onChange={setOldPin} autoFocus />}
      <PinField label={mode === 'change' ? text('নতুন PIN', 'New PIN') : 'PIN'} value={pin} onChange={setPin} autoFocus={mode !== 'change'} />
      {mode !== 'restore' && <PinField label={text('আবার PIN দিন', 'Confirm PIN')} value={confirm} onChange={setConfirm} />}
      {needKey && <TextField label={text('আগের রিকভারি কী', 'Your recovery key')} value={recoveryKey} onChange={(event) => setRecoveryKey(event.target.value)} autoComplete="off" spellCheck={false} />}
      <div className="flex gap-2">
        <Button type="submit" disabled={busy}>{busy ? <Loader2 className="size-4 animate-spin" aria-hidden /> : mode === 'restore' ? text('ফিরিয়ে আনুন', 'Restore') : text('সেভ', 'Save')}</Button>
        <Button type="button" variant="ghost" disabled={busy} onClick={reset}>{text('বাতিল', 'Cancel')}</Button>
      </div>
    </form>
  );
}

function HistorySection() {
  const { t, locale } = useI18n();
  const toast = useToast();
  const [transferCode, setTransferCode] = useState('');
  const [transferring, setTransferring] = useState(false);
  const [pending, setPending] = useState(false);
  const [incoming, setIncoming] = useState<Array<{ deviceId: string; identityKey: string; name: string }>>([]);
  const historyText = (bn: string, en: string) => locale === 'bn' ? bn : en;
  const ownKey = historyTransferCode()?.split('.')[1];
  const [mode, setMode] = useState<'create' | 'restore' | null>(null);
  const [key, setKey] = useState('');
  const [backup, setBackup] = useState<{ deviceId: string } | null>(null);
  const [backupComplete, setBackupComplete] = useState(false);
  const refreshBackup = async () => {
    const data = await api<{ backup: { deviceId: string } | null; complete: boolean }>('/chat/history/backup');
    setBackup(data.backup); setBackupComplete(data.complete);
    return data.backup;
  };
  const begin = async () => {
    try {
      const backup = await refreshBackup();
      await ready();
      setKey(backup ? '' : newRecoveryCode());
      setMode(backup ? 'restore' : 'create');
    } catch { toast(t.errors.generic, 'error'); }
  };
  const runBackup = async () => {
    setTransferring(true);
    try {
      const { saved, restored } = await recoverHistory(key.trim(), mode === 'create');
      await refreshRestoredHistory();
      await refreshBackup();
      toast(saved.unreadable || restored.unreadable ? historyText('কিছু বার্তার জন্য যে ডিভাইসে সেগুলো দেখা যায় সেখানে একই কী ব্যবহার করুন।', 'Use the same key on a device that can read the remaining messages.')
        : mode === 'create' ? historyText('চ্যাট ব্যাকআপ হয়েছে। নতুন বার্তাও সংরক্ষিত হবে।', 'Readable chats backed up. New messages are protected automatically.')
        : historyText(`${restored.added}টি বার্তা ফিরেছে।`, `${restored.added} messages restored.`));
      setKey(''); setMode(null);
    } catch { toast(historyText('সম্পূর্ণ হয়নি। সংরক্ষিত কী ও সংযোগ যাচাই করে আবার চেষ্টা করুন।', 'Could not finish. Check your saved key and connection, then retry.'), 'error'); }
    finally { setTransferring(false); }
  };

  const loadRequests = async () => {
    const [requests, devices] = await Promise.all([
      api<{ pending: boolean; incoming: Array<{ deviceId: string; identityKey: string }> }>('/chat/history/requests'),
      api<{ devices: DeviceInfo[] }>('/auth/devices'),
    ]);
    setPending(requests.pending);
    setIncoming(requests.incoming.flatMap((request) => {
      const device = devices.devices.find((listed) => listed.id === request.deviceId);
      return device ? [{ ...request, name: device.name }] : [];
    }));
  };

  useEffect(() => { void loadRequests().catch(() => {}); void refreshBackup().catch(() => {}); }, []);

  const requestHistory = async () => {
    try {
      await api('/chat/history/requests', { method: 'POST', body: {} });
      setPending(true);
    } catch (error) {
      toast(error instanceof ApiError ? error.message : t.errors.generic, 'error');
    }
  };

  const copyTransferCode = async () => {
    try {
      const code = historyTransferCode();
      if (!code) throw new Error('Device keys are loading.');
      await navigator.clipboard.writeText(code);
      toast(historyText('এই ডিভাইসের কোড কপি হয়েছে', 'Device code copied'));
    } catch {
      toast(t.errors.generic, 'error');
    }
  };

  const sendHistory = async (code = transferCode) => {
    setTransferring(true);
    try {
      const { added, unreadable } = await transferHistory(code);
      setTransferCode('');
      const count = new Intl.NumberFormat(locale);
      toast(historyText(`${count.format(added)}টি বার্তার চাবি পাঠানো হয়েছে। ${count.format(unreadable)}টি খোলা যায়নি।`, `Transferred ${count.format(added)} message keys. ${count.format(unreadable)} could not be opened.`));
      void loadRequests().catch(() => {});
    } catch {
      toast(historyText('পাঠানো যায়নি। অন্য ডিভাইসের কোড যাচাই করে আবার চেষ্টা করুন।', 'Transfer failed. Check the code from your other device and try again.'), 'error');
    } finally {
      setTransferring(false);
    }
  };

  return (
    <Panel title={historyText('এনক্রিপ্ট করা চ্যাট ইতিহাস', 'Encrypted chat history')}>
      <div className="space-y-3">
        <BackupPin onChanged={() => void refreshBackup().catch(() => {})} />
        {backup && <div className="flex flex-wrap items-center gap-3 text-sm">
          <span className={backupComplete ? 'text-success' : 'text-muted'}>{backupComplete ? historyText('চ্যাট ব্যাকআপ সম্পূর্ণ', 'Chat backup complete') : historyText('কিছু বার্তার ব্যাকআপ বাকি', 'Some messages still need backup')}</span>
          <Button size="sm" variant="ghost" disabled={transferring} onClick={async () => {
            if (!window.confirm(historyText('রিকভারি কী ও এর ব্যাকআপ সরাবেন? ডিভাইসে থাকা চ্যাট থাকবে।', 'Remove this key and its backup? Chats on signed-in devices stay available.'))) return;
            try { await api(`/chat/history/backup/${backup.deviceId}`, { method: 'DELETE' }); setMode(null); setKey(''); await refreshBackup(); }
            catch (error) { toast(error instanceof ApiError ? error.message : t.errors.generic, 'error'); }
          }}>{historyText('ব্যাকআপ সরান', 'Remove backup')}</Button>
        </div>}
        <details open={pending || incoming.length > 0 || !!mode || undefined}><summary className="cursor-pointer py-2 font-semibold">{historyText('অন্য উপায়ে ফিরিয়ে আনুন', 'Other ways to restore')}</summary>
        <div className="space-y-3">
        {!mode ? backup && <Button variant="ghost" onClick={() => void begin()}>{backup
          ? historyText('রিকভারি কী ব্যবহার করুন', 'Use recovery key')
          : historyText('রিকভারি কী তৈরি করুন', 'Set up a recovery key')}</Button> : <div className="space-y-3">
          {mode === 'create' ? <><code className="block break-all rounded-xl bg-surface-2 p-3 select-all">{key}</code>
            <Button variant="ghost" onClick={() => void navigator.clipboard.writeText(key).then(() => toast(historyText('কপি হয়েছে', 'Key copied'))).catch(() => toast(t.errors.generic, 'error'))}>{historyText('কী কপি করুন', 'Copy key')}</Button></>
            : <>
              <TextField label={historyText('সংরক্ষিত রিকভারি কী', 'Saved recovery key')} value={key} onChange={e => setKey(e.target.value)} autoComplete="off" spellCheck={false} />
              <Button variant="ghost" onClick={() => void navigator.clipboard.readText().then((text) => setKey(text.trim())).catch(() => toast(historyText('কীটি ইনপুটে পেস্ট করুন।', 'Paste the key into the field.'), 'info'))}>
                {historyText('কী পেস্ট করুন', 'Paste key')}
              </Button>
            </>}
          <Button disabled={transferring || !key} onClick={() => void runBackup()}>{transferring ? historyText('চলছে…', 'Working…') : mode === 'create' ? historyText('কী সংরক্ষণ করেছি', 'I saved my key') : historyText('চ্যাট ফিরিয়ে আনুন', 'Restore chats')}</Button>
          <Button variant="ghost" disabled={transferring} onClick={() => { setMode(null); setKey(''); }}>{historyText('বাতিল', 'Cancel')}</Button>
        </div>}
        {pending && ownKey && <p className="text-sm text-muted">{historyText('এই ডিভাইসের যাচাই কোড', 'This device’s verification code')} <code className="font-bold text-text">{historyApprovalCode(ownKey)}</code></p>}
        <div className="flex flex-wrap gap-2">
          <Button size="sm" disabled={pending || transferring} onClick={() => void requestHistory()}>{pending ? historyText('অনুমোদনের অপেক্ষায়', 'Awaiting approval') : historyText('চ্যাট ইতিহাস ফিরিয়ে আনুন', 'Restore chat history')}</Button>
          <Button size="sm" variant="ghost" onClick={() => void loadRequests().catch(() => toast(t.errors.generic, 'error'))}>{historyText('অনুরোধ দেখুন', 'Refresh requests')}</Button>
        </div>
        {incoming.map((request) => (
          <div key={request.deviceId} className="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-border p-3">
            <span className="font-semibold">{request.name}</span>
            <Button size="sm" variant="ghost" disabled={transferring} onClick={() => {
              const code = window.prompt(historyText(`${request.name} ডিভাইসে দেখানো যাচাই কোডটি দিন।`, `Enter the verification code shown on ${request.name}.`));
              if (code == null) return;
              if (code.replace(/\s/g, '') !== historyApprovalCode(request.identityKey)) {
                toast(historyText('যাচাই কোড মিলছে না।', 'The verification code does not match.'), 'error');
                return;
              }
              void sendHistory(`${request.deviceId}.${request.identityKey}`);
            }}>{historyText('অনুমোদন দিন', 'Approve')}</Button>
          </div>
        ))}
        <Button size="sm" variant="ghost" onClick={() => void copyTransferCode()}>{historyText('এই ডিভাইসের কোড কপি করুন', 'Copy this device’s code')}</Button>
        <form className="space-y-3" onSubmit={(event) => { event.preventDefault(); if (!transferring && transferCode.trim()) void sendHistory(); }}>
          <TextField label={historyText('অন্য ডিভাইসের কোড', 'Other device’s code')} value={transferCode} onChange={(event) => setTransferCode(event.target.value)} autoCapitalize="none" spellCheck={false} disabled={transferring} />
          <Button type="submit" disabled={transferring || !transferCode.trim()}>{transferring ? historyText('পাঠানো হচ্ছে…', 'Transferring…') : historyText('চ্যাট ইতিহাস পাঠান', 'Send chat history')}</Button>
        </form>
        </div>
        </details>
      </div>
    </Panel>
  );
}

function AppearanceSection() {
  const { t, locale, setLocale } = useI18n();
  const { choice, setChoice } = useTheme();
  const { user } = useSession();
  const [font, setFont] = useState('system');
  useEffect(() => setFont(getAppFont(locale)), [locale]);
  return (
    <div className="space-y-6">
      <Panel title={t.settings.theme}>
        <div className="grid grid-cols-3 gap-3">
          {([
            ['light', t.settings.light, Sun],
            ['dark', t.settings.dark, Moon],
            ['system', t.settings.system, Monitor],
          ] as const).map(([value, label, Icon]) => (
            <button
              key={value}
              onClick={() => setChoice(value)}
              aria-pressed={choice === value}
              className={clsx(
                'flex flex-col items-center gap-3 rounded-2xl border-2 p-4 font-semibold transition-all',
                choice === value ? 'border-brand bg-brand-soft text-brand' : 'border-border text-muted hover:border-border-strong hover:text-text',
              )}
            >
              <span className={clsx('flex h-16 w-full items-end justify-center rounded-xl p-2', value === 'dark' ? 'bg-[#101619]' : value === 'light' ? 'bg-[#f1f3f8]' : 'bg-gradient-to-r from-[#f1f3f8] from-50% to-[#101619] to-50%')}>
                <span className="h-2 w-2/3 rounded-full bg-brand-gradient" />
              </span>
              <span className="flex items-center gap-1.5 text-sm"><Icon className="size-4" aria-hidden />{label}</span>
            </button>
          ))}
        </div>
      </Panel>
      {user && <Panel title={locale === 'bn' ? 'ডিফল্ট চ্যাট থিম' : 'Default chat theme'}><ChatThemePicker user={user.id} /></Panel>}
      <Panel title={locale === 'bn' ? 'অ্যাপের ফন্ট' : 'App font'}>
        <label className="flex flex-wrap items-center justify-between gap-3 font-semibold">
          <span>{locale === 'bn' ? 'বাংলা ফন্ট' : 'English font'}</span>
          <select className="rounded-xl border border-border bg-surface-2 px-3 py-2.5" value={font} onChange={(event) => {
            setAppFont(locale, event.target.value);
            setFont(event.target.value);
          }}>
            <option value="system">{locale === 'bn' ? 'ডিভাইসের ফন্ট' : 'Device font'}</option>
            {Object.entries(appFonts[locale]).map(([value, name]) => <option key={value} value={value}>{name}</option>)}
          </select>
        </label>
      </Panel>
      <Panel title={t.settings.language}>
        <div className="flex items-center justify-between gap-4">
          <span className="flex items-center gap-2 font-semibold"><Globe className="size-5 text-muted" aria-hidden />{t.settings.language}</span>
          <Segmented label={t.settings.language} value={locale} onChange={setLocale} options={[{ value: 'bn', label: 'বাংলা' }, { value: 'en', label: 'English' }]} />
        </div>
      </Panel>
    </div>
  );
}

function NotificationSection() {
  const { locale } = useI18n();
  const userId = useSession().user?.id;
  const toast = useToast();
  const t = (bn: string, en: string) => locale === 'bn' ? bn : en;
  const [prefs, setPrefs] = useState<NotificationPreferences | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    if (!userId) return;
    const controller = new AbortController();
    void loadNotificationPreferences(userId, true, controller.signal).then(
      (value) => { if (!controller.signal.aborted) setPrefs(value); },
      () => { if (!controller.signal.aborted) setPrefs(null); },
    ).finally(() => { if (!controller.signal.aborted) setLoading(false); });
    return () => controller.abort();
  }, [attempt, userId]);
  const save = async (value: NotificationPreferences) => {
    if (!userId) return;
    setSaving(true);
    try {
      await saveNotificationPreferences(userId, value);
      setPrefs(value);
    } catch {
      toast(t('সেটিংস সেভ হয়নি।', 'Could not save settings.'), 'error');
    } finally {
      setSaving(false);
    }
  };
  return <div className="space-y-6">
    <Panel title={t('নোটিফিকেশন', 'Notifications')}>
      {loading ? <p role="status">{t('লোড হচ্ছে…', 'Loading…')}</p>
        : !prefs ? <Button onClick={() => { setLoading(true); setAttempt(attempt + 1); }}>{t('আবার চেষ্টা', 'Retry')}</Button>
        : <div inert={saving} className="divide-y divide-border">
          {([
            ['messages', t('ব্যক্তিগত মেসেজ', 'Direct messages')],
            ['groups', t('গ্রুপ মেসেজ', 'Group messages')],
            ['calls', t('কল', 'Calls')],
            ['showPreview', t('মেসেজ প্রিভিউ', 'Message previews')],
          ] as const).map(([key, label]) => <div key={key} className="flex items-center justify-between gap-4 py-3">
            <span className="font-medium">{label}</span>
            <Switch checked={prefs[key]} label={label} onChange={(enabled) => void save({ ...prefs, [key]: enabled })} />
          </div>)}
          <label className="flex flex-wrap items-center justify-between gap-3 py-3">
            <span className="font-medium">{t('মিউট করা গ্রুপে মেনশন', 'Mentions in muted groups')}</span>
            <select value={prefs.mutedGroupMentions} disabled={!prefs.groups || saving}
              className="max-w-full rounded-xl border border-border bg-surface-2 px-3 py-2 text-sm text-text"
              onChange={(event) => void save({ ...prefs, mutedGroupMentions: event.target.value as NotificationPreferences['mutedGroupMentions'] })}>
              <option value="personal">{t('শুধু আমাকে মেনশন করলে', 'Only when I’m mentioned')}</option>
              <option value="everyone">{t('আমাকে বা @all মেনশন করলে', 'Mentions of me and @all')}</option>
              <option value="off">{t('বন্ধ', 'Off')}</option>
            </select>
          </label>
          <Button variant="ghost" onClick={() => void save(notificationDefaults)}>{t('ডিফল্ট ফিরিয়ে আনুন', 'Reset preferences')}</Button>
        </div>}
    </Panel>
    <Panel title={t('ব্রাউজারের অনুমতি', 'Browser permission')}>
      <Button variant="outline" onClick={async () => {
        if (typeof Notification !== 'undefined' && (await Notification.requestPermission()) === 'granted') {
          await registerWebPush();
          toast(t('ব্রাউজারে নোটিফিকেশন অনুমোদিত', 'Browser notifications are allowed'), 'success');
        } else {
          toast(t('ব্রাউজার সেটিংসে Talkie-এর নোটিফিকেশন অনুমতি দেখুন', 'Check Talkie’s notification permission in browser settings'));
        }
      }}>{t('ব্রাউজারে নোটিফিকেশন চালু করুন', 'Allow browser notifications')}</Button>
    </Panel>
  </div>;
}

function Skeleton({ rows }: { rows: number }) {
  return (
    <div className="space-y-3 rounded-3xl border border-border bg-surface p-6">
      {Array.from({ length: rows }, (_, index) => (
        <div key={index} className="flex items-center justify-between">
          <div className="h-4 w-1/3 animate-pulse rounded bg-surface-3" />
          <div className="h-9 w-48 animate-pulse rounded-xl bg-surface-2" />
        </div>
      ))}
    </div>
  );
}
