import React, { useEffect, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { getPublicPropertyQrMetadata } from '../../features/properties/propertyApi';
import '../../features/onboarding/onboarding.css';

const PROPERTY_ID_PATTERN = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const QR_TOKEN_ROUTE_PATTERN = /^#\/join-pg\/([0-9a-f]{32})$/;

export const JoinPropertyPage: React.FC = () => {
  const { propertyId = '' } = useParams<{ propertyId: string }>();
  const navigate = useNavigate();
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [retry, setRetry] = useState(0);

  useEffect(() => {
    let active = true;
    setLoading(true);
    setError('');

    if (!PROPERTY_ID_PATTERN.test(propertyId)) {
      setError('This joining link is invalid or no longer available.');
      setLoading(false);
      return () => { active = false; };
    }

    void getPublicPropertyQrMetadata([propertyId], true)
      .then(([metadata]) => {
        if (!metadata?.onboardingEligible || metadata.status !== 'READY' || !metadata.onboardingUrl) {
          throw new Error('This PG QR is not available for joining.');
        }

        const route = new URL(metadata.onboardingUrl).hash;
        const match = QR_TOKEN_ROUTE_PATTERN.exec(route);
        if (!match) {
          throw new Error('The PG joining link is invalid. Ask the owner for a current QR code.');
        }

        if (active) navigate(`/join-pg/${match[1]}`, { replace: true });
      })
      .catch((reason: unknown) => {
        if (active) {
          setError(reason instanceof Error ? reason.message : 'The PG joining link could not be validated.');
        }
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => { active = false; };
  }, [navigate, propertyId, retry]);

  return (
    <main className="on-public">
      <div className="on-page">
        <Link to="/">PG Buddy</Link>
        {loading ? (
          <div className="on-skeleton" role="status">Validating PG joining link...</div>
        ) : (
          <section className="on-panel">
            <h1>PG joining link unavailable</h1>
            <p className="on-error" role="alert">{error}</p>
            <div className="on-actions">
              <button type="button" className="on-primary" onClick={() => setRetry((value) => value + 1)}>Retry</button>
              <Link to="/tenant/explore">Explore PGs</Link>
            </div>
          </section>
        )}
      </div>
    </main>
  );
};
