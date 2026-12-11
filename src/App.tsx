import React from 'react';
import { HashRouter, Navigate, Route, Routes } from 'react-router-dom';
import { ThemeProvider } from './context/ThemeContext';
import { PGFinderProvider } from './context/PGFinderContext';
import { AuthProvider } from './auth/AuthContext';
import { RequireRole } from './auth/RequireRole';
import { TenantLayout } from './layouts/TenantLayout';
import { TenantAccountPage, TenantSettingsPage, TenantLanguagePage, TenantEditProfilePage, TenantNotificationsPage, TenantRequestsPage, TenantConnectPage, TenantRewardsPage, TenantSupportPage, TenantMaintenancePage } from './pages/tenant/TenantServicePages';
import { DashboardShell } from './layouts/DashboardShell';

import { LandingPage } from './pages/public/LandingPage';
import { AuthPage } from './pages/public/AuthPage';
import { JoinPropertyPage } from './pages/public/JoinPropertyPage';

import { TenantHomePage } from './pages/tenant/TenantHomePage';
import { TenantExplorePage } from './pages/tenant/TenantExplorePage';
import { TenantMyPgPage } from './pages/tenant/TenantMyPgPage';
import { TenantExpensesPage } from './pages/tenant/TenantExpensesPage';
import { TenantProfilePage } from './pages/tenant/TenantProfilePage';

import { OwnerDashboardPage } from './pages/owner/OwnerDashboardPage';
import { OwnerPropertiesPage } from './pages/owner/OwnerPropertiesPage';
import { OwnerPropertyDetailsPage } from './pages/owner/OwnerPropertyDetailsPage';
import { OwnerVacanciesPage } from './pages/owner/OwnerVacanciesPage';
import { OwnerTenantsPage } from './pages/owner/OwnerTenantsPage';
import { OwnerFinancePage } from './pages/owner/OwnerFinancePage';
import { OwnerMaintenancePage } from './pages/owner/OwnerMaintenancePage';
import { OwnerTrackingPage } from './pages/owner/OwnerTrackingPage';
import { OwnerReportsPage } from './pages/owner/OwnerReportsPage';
import { OwnerReviewsPage } from './pages/owner/OwnerReviewsPage';
import { OwnerProfilePage } from './pages/owner/OwnerProfilePage';
import { OwnerMorePage } from './pages/owner/OwnerMorePage';

import { AdminDashboardPage } from './pages/admin/AdminDashboardPage';
import { AdminPropertiesPage } from './pages/admin/AdminPropertiesPage';
import { AdminApprovalsPage } from './pages/admin/AdminApprovalsPage';
import { AdminUsersPage } from './pages/admin/AdminUsersPage';
import { AdminInvitationsPage } from './pages/admin/AdminInvitationsPage';
import { AdminDocumentsPage } from './pages/admin/AdminDocumentsPage';
import { AdminSubscriptionsPage } from './pages/admin/AdminSubscriptionsPage';
import { AdminPromotionsPage } from './pages/admin/AdminPromotionsPage';
import { AdminNotificationsPage } from './pages/admin/AdminNotificationsPage';
import { AdminSupportPage } from './pages/admin/AdminSupportPage';
import { AdminAuditPage } from './pages/admin/AdminAuditPage';
import { AdminProfilePage } from './pages/admin/AdminProfilePage';
import { AdminMorePage } from './pages/admin/AdminMorePage';

import { ConnectEventsPage } from './pages/shared/ConnectEventsPage';
import { LocalServicesPage } from './pages/shared/LocalServicesPage';
import { ReferralPage } from './pages/shared/ReferralPage';
import { MorePage, OwnerMoreRoute } from './pages/shared/MorePage';
import { TenantOnboardingPage } from './pages/owner/TenantOnboardingPage';
import { TrackingAnalyticsPage } from './pages/owner/TrackingAnalyticsPage';
import { TenantVisitorPassPage } from './pages/tenant/TenantVisitorPassPage';
import { OwnerVisitorManagementPage } from './pages/owner/OwnerVisitorManagementPage';
import { VisitorRequestPage } from './pages/shared/VisitorRequestPage';
import { TenantPgDetailsPage } from './pages/tenant/TenantPgDetailsPage';

export default function App() {
  return (
    <ThemeProvider>
      <AuthProvider>
       <PGFinderProvider>
        <HashRouter>
          <Routes>
            {/* Public Routes */}
            <Route path="/" element={<LandingPage />} />
            <Route path="/auth" element={<AuthPage />} />
            <Route path="/join/:propertyId" element={<JoinPropertyPage />} />
            <Route path="/visitor-request/:requestId" element={<VisitorRequestPage />} />

            {/* Tenant Dashboard */}
            <Route path="/tenant" element={<TenantLayout />}>
              <Route index element={<Navigate to="home" replace />} />
              <Route path="home" element={<RequireRole role="TENANT"><TenantHomePage /></RequireRole>} />
              <Route path="explore" element={<TenantExplorePage />} />
              <Route path="explore/:propertyId" element={<TenantPgDetailsPage />} />
              <Route path="events" element={<RequireRole role="TENANT"><ConnectEventsPage /></RequireRole>} />
              <Route path="local" element={<RequireRole role="TENANT"><LocalServicesPage /></RequireRole>} />
              <Route path="my-pg" element={<RequireRole role="TENANT"><TenantMyPgPage /></RequireRole>} />
              <Route path="expenses" element={<RequireRole role="TENANT"><TenantExpensesPage /></RequireRole>} />
              <Route path="profile" element={<RequireRole role="TENANT"><TenantAccountPage /></RequireRole>} />
              <Route path="account-preferences" element={<RequireRole role="TENANT"><TenantProfilePage /></RequireRole>} />
              <Route path="connect" element={<RequireRole role="TENANT"><TenantConnectPage /></RequireRole>} />
              <Route path="settings" element={<RequireRole role="TENANT"><TenantSettingsPage /></RequireRole>} />
              <Route path="language" element={<RequireRole role="TENANT"><TenantLanguagePage /></RequireRole>} />
              <Route path="edit-profile" element={<RequireRole role="TENANT"><TenantEditProfilePage /></RequireRole>} />
              <Route path="notifications" element={<RequireRole role="TENANT"><TenantNotificationsPage /></RequireRole>} />
              <Route path="requests" element={<RequireRole role="TENANT"><TenantRequestsPage /></RequireRole>} />
              <Route path="rewards" element={<RequireRole role="TENANT"><TenantRewardsPage /></RequireRole>} />
              <Route path="support" element={<RequireRole role="TENANT"><TenantSupportPage /></RequireRole>} />
              <Route path="maintenance" element={<RequireRole role="TENANT"><TenantMaintenancePage /></RequireRole>} />
              <Route path="referrals" element={<RequireRole role="TENANT"><ReferralPage role="TENANT" /></RequireRole>} />
              <Route path="more" element={<RequireRole role="TENANT"><MorePage role="TENANT" /></RequireRole>} />
              <Route path="visitor-pass" element={<RequireRole role="TENANT"><TenantVisitorPassPage /></RequireRole>} />
            </Route>

            {/* PG Owner Dashboard */}
            <Route path="/owner" element={<RequireRole role="PG_OWNER"><DashboardShell role="PG_OWNER" /></RequireRole>}>
              <Route index element={<Navigate to="dashboard" replace />} />
              <Route path="dashboard" element={<OwnerDashboardPage />} />
              <Route path="properties" element={<OwnerPropertiesPage />} />
              <Route path="properties/:propertyId" element={<OwnerPropertyDetailsPage />} />
              <Route path="vacancies" element={<OwnerVacanciesPage />} />
              <Route path="floors" element={<OwnerVacanciesPage />} />
              <Route path="floors-beds" element={<OwnerVacanciesPage />} />
              <Route path="floors-beds/:propertyId" element={<OwnerVacanciesPage />} />
              <Route path="floors-beds/:propertyId/:floorId" element={<OwnerVacanciesPage />} />
              <Route path="floors-beds/:propertyId/:floorId/:roomId" element={<OwnerVacanciesPage />} />
              <Route path="rooms-beds" element={<Navigate to="/owner/floors-beds" replace />} />
              <Route path="tenants" element={<OwnerTenantsPage />} />
              <Route path="tenant-onboarding" element={<TenantOnboardingPage />} />
              <Route path="tenant-onboarding/add" element={<TenantOnboardingPage />} />
              <Route path="finance" element={<OwnerFinancePage />} />
              <Route path="expenses" element={<OwnerFinancePage />} />
              <Route path="maintenance" element={<OwnerMaintenancePage />} />
              <Route path="rules" element={<OwnerMaintenancePage />} />
              <Route path="tracking" element={<Navigate to="/owner/tracking-analytics" replace />} />
              <Route path="reports" element={<Navigate to="/owner/tracking-analytics?tab=reports" replace />} />
              <Route path="tracking-analytics" element={<TrackingAnalyticsPage />} />
              <Route path="reviews" element={<OwnerReviewsPage />} />
              <Route path="profile" element={<OwnerProfilePage />} />
              <Route path="referrals" element={<ReferralPage role="PG_OWNER" />} />
              <Route path="events" element={<ConnectEventsPage />} />
              <Route path="local" element={<LocalServicesPage />} />
              <Route path="more" element={<OwnerMoreRoute />} />
              <Route path="visitor-management" element={<OwnerVisitorManagementPage />} />
            </Route>

            {/* Super Admin Dashboard */}
            <Route path="/admin" element={<RequireRole role="SUPER_ADMIN"><DashboardShell role="SUPER_ADMIN" /></RequireRole>}>
              <Route index element={<Navigate to="dashboard" replace />} />
              <Route path="dashboard" element={<AdminDashboardPage />} />
              <Route path="properties" element={<AdminPropertiesPage />} />
              <Route path="approvals" element={<AdminApprovalsPage />} />
              <Route path="locations" element={<AdminApprovalsPage forcedTab="location" />} />
              <Route path="documents" element={<AdminDocumentsPage />} />
              <Route path="users" element={<AdminUsersPage />} />
              <Route path="invitations" element={<RequireRole role="SUPER_ADMIN" superAdminOnly><AdminInvitationsPage /></RequireRole>} />
              <Route path="subscriptions" element={<AdminSubscriptionsPage />} />
              <Route path="featured" element={<AdminPromotionsPage forcedSection="featured" />} />
              <Route path="local-ads" element={<AdminPromotionsPage forcedSection="local-ads" />} />
              <Route path="notifications" element={<AdminNotificationsPage />} />
              <Route path="support" element={<AdminSupportPage />} />
              <Route path="audit" element={<AdminAuditPage />} />
              <Route path="profile" element={<AdminProfilePage />} />
              <Route path="more" element={<AdminMorePage />} />
            </Route>

            <Route path="*" element={<Navigate to="/" replace />} />
          </Routes>
        </HashRouter>
       </PGFinderProvider>
      </AuthProvider>
    </ThemeProvider>
  );
}
