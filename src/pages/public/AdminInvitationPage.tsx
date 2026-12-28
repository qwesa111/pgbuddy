import React from 'react';
import { useNavigate } from 'react-router-dom';
import { ShieldCheck } from 'lucide-react';

export const AdminInvitationPage: React.FC = () => {
  const navigate = useNavigate();
  return (
    <section className="space-y-4 text-center">
      <ShieldCheck className="mx-auto text-[#047857]" size={34} />
      <h1 className="text-xl font-bold">Admin Invitation</h1>
      <p className="text-sm text-[#64748B] dark:text-[#9CA3AF]">
        Admin invitations are managed by the backend. Use the demo sign-in to access the admin dashboard.
      </p>
      <button
        type="button"
        onClick={() => navigate('/auth')}
        className="w-full min-h-12 rounded-xl bg-[#047857] text-white text-sm font-semibold"
      >
        Back to Sign In
      </button>
    </section>
  );
};
