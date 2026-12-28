import React, { useEffect, useRef, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { FullScreenActionPage } from '../../components/ui/FullScreenActionPage';
import { OwnerPropertiesPage } from './OwnerPropertiesPage';
import './ownerFoodMenu.css';
import './foodReferenceEditor.css';

type FoodEditorTab = 'settings' | 'timings' | 'menu' | 'facilities';

export function OwnerPropertyModulePage({
  propertyId: propertyIdOverride,
  section: sectionOverride,
  initialFoodTab,
  initialMenuDay,
  initialClearFood = false,
  onClose,
  closing = false,
  stackLevel = 0,
}: {
  propertyId?: string;
  section?: string;
  initialFoodTab?: FoodEditorTab;
  initialMenuDay?: number;
  initialClearFood?: boolean;
  onClose?: () => void;
  closing?: boolean;
  stackLevel?: number;
}) {
  const route = useParams<{ propertyId: string; section: string }>();
  const navigate = useNavigate();
  const propertyId = propertyIdOverride ?? route.propertyId;
  const section = sectionOverride ?? route.section;
  const [closingFromEditor, setClosingFromEditor] = useState(false);
  const closeTimer = useRef<number | null>(null);
  const validSection = ['basic', 'location', 'photos', 'food', 'rules', 'facilities'].includes(section ?? '');

  useEffect(() => () => {
    if (closeTimer.current !== null) window.clearTimeout(closeTimer.current);
  }, []);

  if (!propertyId || !validSection) {
    return <div role="alert">Unknown property module. <Link to="/owner/properties">My Properties</Link></div>;
  }

  const closePage = onClose ?? (() => navigate(`/owner/properties/${propertyId}/edit`));
  const closeFromEditor = () => {
    if (closingFromEditor || closing) return;
    setClosingFromEditor(true);
    closeTimer.current = window.setTimeout(closePage, 260);
  };

  const moduleContent = (
    <OwnerPropertiesPage
      key={`${propertyId}:${section}`}
      modulePropertyId={propertyId}
      moduleSectionOverride={section}
      initialFoodTab={initialFoodTab}
      initialMenuDay={initialMenuDay}
      initialClearFood={initialClearFood}
      onModuleClose={section === 'food' ? closeFromEditor : undefined}
    />
  );
  if (section !== 'food') return moduleContent;
  return (
    <FullScreenActionPage
      title="Food & Mess"
      backButton
      closing={closing || closingFromEditor}
      stackLevel={stackLevel}
      className="owner-food-action-page food-reference-page"
      onClose={closePage}
    >
      {moduleContent}
    </FullScreenActionPage>
  );
}
