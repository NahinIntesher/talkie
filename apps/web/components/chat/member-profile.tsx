'use client';

import { useEffect, useState } from 'react';
import { MessageCircle } from 'lucide-react';
import { useRouter } from 'next/navigation';
import { Avatar, Button } from '@/components/ui/primitives';
import { Dialog } from '@/components/ui/overlay';
import { useToast } from '@/components/ui/toast';
import { loadProfiles, startDirect } from '@/lib/chat/engine';
import { nameOf, useChat } from '@/lib/chat/store';
import { useI18n } from '@/lib/i18n';

export function MemberProfileDialog({ userId, onClose }: { userId: string; onClose: () => void }) {
  const { locale } = useI18n();
  const t = (bn: string, en: string) => locale === 'bn' ? bn : en;
  const router = useRouter();
  const toast = useToast();
  const profile = useChat((state) => state.profiles[userId]);
  const me = useChat((state) => state.me?.userId);
  const name = useChat((state) => nameOf(state, userId, t('আপনি', 'You')));
  const [loading, setLoading] = useState(true);
  const [opening, setOpening] = useState(false);
  useEffect(() => {
    let active = true;
    void loadProfiles([userId]).finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [userId]);
  const message = async () => {
    setOpening(true);
    try {
      const id = await startDirect(userId);
      onClose();
      router.push('/app?c=' + id, { scroll: false });
    } catch {
      setOpening(false);
      toast(t('চ্যাট খোলা যায়নি', 'Couldn’t open the chat'), 'error');
    }
  };
  return <Dialog open onClose={onClose} title={t('প্রোফাইল', 'Profile')}>
    <div className="flex flex-col items-center overflow-y-auto px-6 pb-6 text-center">
      {profile ? <>
        <Avatar name={name} src={profile.avatarUrl} size={72} />
        <p className="mt-3 break-words text-xl font-semibold">{name}</p>
        {profile.username && <p className="text-sm text-muted">@{profile.username}</p>}
        {profile.about && <p className="mt-2 break-words text-sm text-text">{profile.about}</p>}
        {userId !== me && <Button className="mt-4" loading={opening} onClick={() => void message()}>
          <MessageCircle className="size-4" /> {t('বার্তা পাঠান', 'Message')}
        </Button>}
      </> : <p role="status" className="py-6 text-muted">{loading ? t('লোড হচ্ছে…', 'Loading…') : t('প্রোফাইলটি পাওয়া যায়নি', 'Profile unavailable')}</p>}
    </div>
  </Dialog>;
}
