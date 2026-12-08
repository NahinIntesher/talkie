import { configDefaults, defineConfig } from 'vitest/config';

// Local scratch output (build/, tools/) and compiled services are never test sources.
export default defineConfig({
  test: {
    exclude: [...configDefaults.exclude, 'build/**', 'tools/**', '**/dist/**', 'apps/mobile/**'],
  },
});
