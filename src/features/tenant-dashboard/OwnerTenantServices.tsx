import React from 'react';
import { useSearchParams } from 'react-router-dom';
import { useOwnerDashboard } from '../../pages/owner/useOwnerDashboard';
import { ComplaintsPage } from './ComplaintsPage';
import { OwnerFoodMenuPage } from '../properties/OwnerFoodMenuPage';

export function OwnerTenantServices({ food = false }: { food?: boolean }) {
  if (food) return <OwnerFoodMenuPage />;
  return <OwnerComplaintsServices />;
}

function OwnerComplaintsServices() {
  const data = useOwnerDashboard();
  const [params, setParams] = useSearchParams();
  const property = params.get('propertyId') || '';

  const changeProperty = (id: string) => {
    setParams((current) => {
      const next = new URLSearchParams(current);
      if (id) next.set('propertyId', id);
      else next.delete('propertyId');
      return next;
    });
  };

  return (
    <ComplaintsPage
      owner
      propertyId={property || null}
      properties={data.records.map(({ id, name }) => ({ id, name }))}
      propertyLoading={data.loading}
      propertyError={data.error}
      propertyPage={data.page}
      propertyTotal={data.total}
      onPropertyChange={changeProperty}
      onPropertyPageChange={data.setPage}
      onPropertyRetry={data.retry}
    />
  );
}
