import React from 'react';
import { Navigate, useLocation, useNavigate } from 'react-router-dom';
import { ArrowRight } from 'lucide-react';
import { useAuth } from '../../auth/AuthContext';

const WelcomeWordmark: React.FC = () => (
  <div className="pg-welcome-wordmark flex items-baseline gap-1 text-5xl font-bold tracking-tight sm:text-6xl" aria-label="PG Buddy">
    <span className="text-[#087F23]">
      <span className="pg-welcome-p">P</span>
      <span className="pg-welcome-g">G</span>
    </span>{' '}
    <span className="text-[#B52B25]">
      <span className="pg-welcome-b">B</span>
      <span className="pg-welcome-u">u</span>
      <span className="pg-welcome-d1">d</span>
      <span className="pg-welcome-d2">d</span>
      <span className="pg-welcome-y">y</span>
    </span>
  </div>
);

export const WelcomePage: React.FC = () => {
  const auth = useAuth();
  const location = useLocation();
  const navigate = useNavigate();

  if (auth.loading) {
    return <div className="min-h-[100dvh] bg-white" aria-busy="true" />;
  }

  if (auth.user) {
    return (
      <Navigate
        to={{ pathname: '/auth', search: location.search }}
        state={location.state}
        replace
      />
    );
  }

  return (
    <main className="pg-welcome fixed inset-0 flex min-h-[100dvh] items-center justify-center overflow-hidden bg-white">
      <WelcomeWordmark />
      <button
        type="button"
        onClick={() => navigate('/auth')}
        className="pg-welcome-button absolute bottom-[calc(2rem+env(safe-area-inset-bottom))] left-6 right-6 mx-auto flex min-h-[52px] w-fit items-center gap-3 rounded-full bg-[#087F23] px-7 text-sm font-semibold text-white shadow-sm"
      >
        Get Started
        <ArrowRight className="h-4 w-4" />
      </button>
    </main>
  );
};
