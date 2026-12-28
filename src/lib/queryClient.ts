import { QueryClient } from '@tanstack/react-query';

export const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      staleTime: 15_000,
      gcTime: 5 * 60_000,
      retry: 1,
      refetchOnWindowFocus: false,
    },
    mutations: {
      retry: 0,
    },
  },
});

let sessionCacheGeneration = 0;
export const getSessionCacheGeneration = () => sessionCacheGeneration;

export async function clearSessionQueryCache(): Promise<void> {
  sessionCacheGeneration += 1;
  const cancelled = queryClient.cancelQueries();
  queryClient.clear();
  await cancelled;
}
