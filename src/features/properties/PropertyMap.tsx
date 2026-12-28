import React from 'react';
import 'leaflet/dist/leaflet.css';
import L from 'leaflet';
import { MapContainer, Marker, TileLayer, useMap, useMapEvents } from 'react-leaflet';
import type { LatLngExpression, LeafletMouseEvent } from 'leaflet';
import { useEffect } from 'react';

const markerIcon = L.divIcon({
  className: 'property-map-marker',
  html: '<span></span>',
  iconSize: [24, 24],
  iconAnchor: [12, 12],
});

function MapPicker({ onPick }: { onPick: (latitude: number, longitude: number) => void }) {
  useMapEvents({
    click(event: LeafletMouseEvent) {
      onPick(event.latlng.lat, event.latlng.lng);
    },
  });
  return null;
}

function MapRecenter({ latitude, longitude }: { latitude: number; longitude: number }) {
  const map = useMap();
  useEffect(() => {
    map.setView([latitude, longitude], 16);
  }, [map, latitude, longitude]);
  return null;
}

// Opt-in sizing for owner panels revealed after a wizard/tab transition.
function MapResizeObserver() {
  const map = useMap();
  useEffect(() => {
    if (typeof ResizeObserver === 'undefined') return;
    let frame = 0;
    const observer = new ResizeObserver(() => {
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(() => map.invalidateSize({ pan: false }));
    });
    observer.observe(map.getContainer());
    return () => { observer.disconnect(); cancelAnimationFrame(frame); };
  }, [map]);
  return null;
}

export const PropertyMap: React.FC<{
  latitude: number | null;
  longitude: number | null;
  onPick: (latitude: number, longitude: number) => void;
  editable?: boolean;
  observeResize?: boolean;
}> = ({ latitude, longitude, onPick, editable = true, observeResize = false }) => {
  const center: LatLngExpression = latitude !== null && longitude !== null
    ? [latitude, longitude]
    : [20.5937, 78.9629];
  const position: LatLngExpression | null = latitude !== null && longitude !== null
    ? [latitude, longitude]
    : null;

  return (
    <div className="overflow-hidden rounded-xl border border-[#E2E8F0] dark:border-[#374151]">
      <MapContainer center={center} zoom={position ? 16 : 5} scrollWheelZoom={editable} className="h-64 w-full">
        {observeResize && <MapResizeObserver />}
        <TileLayer
          attribution='&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors'
          url="https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png"
        />
        {latitude !== null && longitude !== null && <MapRecenter latitude={latitude} longitude={longitude} />}
        {editable && <MapPicker onPick={onPick} />}
        {position && (
          <Marker
            position={position}
            icon={markerIcon}
            draggable={editable}
            eventHandlers={editable ? {
              dragend(event) {
                const marker = event.target as L.Marker;
                const next = marker.getLatLng();
                onPick(next.lat, next.lng);
              },
            } : undefined}
          />
        )}
      </MapContainer>
      <p className="bg-white px-3 py-2 text-xs text-[#64748B] dark:bg-[#111827] dark:text-[#9CA3AF]">
        {!editable ? 'Submitted location.' : position ? 'Drag the pin or tap the map to adjust the location.' : 'Tap the map to place the property pin. No location is selected yet.'}
      </p>
    </div>
  );
};
