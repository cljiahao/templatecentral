export default defineConfig({
  server: {
    proxy: {
      '/api': {
        // FastAPI :8000; for NestJS use whatever PORT you moved it to, see Port alignment
        target: 'http://localhost:8000',
        changeOrigin: true,
        rewrite: (path) => path.replace(/^\/api/, ''),
      },
    },
  },
});
