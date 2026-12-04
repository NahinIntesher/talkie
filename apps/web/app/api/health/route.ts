import release from '@/public/android-release.json';

export function GET() {
  return Response.json({ version: release.version }, { headers: { 'Cache-Control': 'no-store' } });
}
