import React, { useState } from 'react';
import { Building2, UserRound } from 'lucide-react';
import { INDIAN_CITIES } from '../../data/cities';

interface RegistrationFormProps {
  onLogin: (email: string) => void;
  onExistingAccount?: (email: string) => void;
  onRegistered?: (role: 'OWNER' | 'TENANT') => void;
  onForgotPassword?: (email: string) => void;
}

export const RegistrationForm: React.FC<RegistrationFormProps> = ({ onLogin }) => {
  const [role, setRole] = useState<'TENANT' | 'OWNER'>('TENANT');
  const [fullName, setFullName] = useState('');
  const [email, setEmail] = useState('');
  const [city, setCity] = useState('');

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    onLogin(email);
  };

  return (
    <form onSubmit={handleSubmit} className="space-y-4">
      <div>
        <h1 className="text-xl font-bold">Create your account</h1>
        <p className="mt-1 text-sm text-[#64748B] dark:text-[#9CA3AF]">Demo registration — select a role to continue.</p>
      </div>

      <div className="grid grid-cols-2 gap-3">
        {([
          { value: 'TENANT', label: 'Tenant', icon: <UserRound size={18} /> },
          { value: 'OWNER', label: 'PG Owner', icon: <Building2 size={18} /> },
        ] as const).map(({ value, label, icon }) => (
          <button
            key={value}
            type="button"
            onClick={() => setRole(value)}
            className={`flex items-center gap-2 rounded-xl border p-3 text-sm font-semibold transition-colors ${
              role === value
                ? 'border-[#047857] bg-[#ECFDF5] dark:bg-emerald-950/30'
                : 'border-[#E2E8F0] dark:border-[#374151]'
            }`}
          >
            {icon} {label}
          </button>
        ))}
      </div>

      <label className="block text-sm font-medium">
        Full name *
        <input
          value={fullName}
          onChange={(e) => setFullName(e.target.value)}
          required
          className="mt-1.5 h-12 w-full rounded-lg border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#1F2937] px-3 text-sm"
        />
      </label>

      <label className="block text-sm font-medium">
        Email address *
        <input
          type="email"
          value={email}
          onChange={(e) => setEmail(e.target.value)}
          required
          className="mt-1.5 h-12 w-full rounded-lg border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#1F2937] px-3 text-sm"
        />
      </label>

      <label className="block text-sm font-medium">
        City
        <select
          value={city}
          onChange={(e) => setCity(e.target.value)}
          className="mt-1.5 h-12 w-full rounded-lg border border-[#E2E8F0] dark:border-[#374151] bg-white dark:bg-[#1F2937] px-3 text-sm"
        >
          <option value="">Select city</option>
          {INDIAN_CITIES.map((c) => <option key={c} value={c}>{c}</option>)}
        </select>
      </label>

      <button
        type="submit"
        className="w-full min-h-12 rounded-lg bg-[#047857] hover:bg-[#065F46] text-white text-sm font-semibold"
      >
        Create Account (Demo)
      </button>

      <p className="text-center text-sm text-[#64748B] dark:text-[#9CA3AF]">
        Already have an account?{' '}
        <button type="button" onClick={() => onLogin(email)} className="font-semibold text-[#047857] dark:text-[#34D399]">
          Log in
        </button>
      </p>
    </form>
  );
};
