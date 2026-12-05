import release from '@/public/android-release.json';

export function GET() {
  const manifest: { version: number; minimumSupportedBuild?: number } = release;
  return Response.json({ version: manifest.version, minimumSupportedBuild: manifest.minimumSupportedBuild ?? manifest.version }, { headers: { 'Cache-Control': 'no-store' } });
}
