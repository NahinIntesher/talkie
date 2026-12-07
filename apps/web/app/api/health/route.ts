import release from '@/public/android-release.json';

export function GET() {
  const manifest: { version: number; versionName?: string | null; minimumSupportedBuild?: number } = release;
  return Response.json({ version: manifest.version, versionName: manifest.versionName ?? null, minimumSupportedBuild: manifest.minimumSupportedBuild ?? manifest.version }, { headers: { 'Cache-Control': 'no-store' } });
}
