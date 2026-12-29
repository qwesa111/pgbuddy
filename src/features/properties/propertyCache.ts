export function propertyQueryKeyMatches(
  queryKey: readonly unknown[],
  propertyId: string,
  revisionId?: string,
): boolean {
  if (queryKey[0] !== 'property') return false;
  const rpcName = queryKey[2];
  const args = queryKey[3];
  if (!rpcName || typeof rpcName !== 'string') return false;
  if (!args || typeof args !== 'object') return false;
  const request = args as Record<string, unknown>;
  if (rpcName === 'get_property_qr_status_v1' || rpcName === 'get_public_property_qr_metadata_v1') {
    return Array.isArray(request.p_property_ids) && request.p_property_ids.includes(propertyId);
  }
  // The public resolver is keyed by token, so a property lifecycle change invalidates its reads.
  if (rpcName === 'resolve_public_property_qr_v1') return true;
  if (rpcName === 'get_public_property_listings_v4'
    || rpcName === 'get_public_property_listings_reviews_v1'
    || rpcName === 'get_public_property_filter_facets'
    || rpcName === 'admin_get_property_filter_facets'
    || rpcName === 'admin_list_property_revisions_v2'
    || rpcName === 'owner_list_property_summaries'
    || rpcName === 'owner_list_property_summaries_v2') {
    return true;
  }
  if (rpcName === 'get_property_inventory_summary_v1'
    || rpcName === 'list_property_inventory_v1'
    || rpcName === 'get_public_property_inventory_v1'
    || rpcName === 'get_public_property_inventory_v2'
    || rpcName === 'get_public_property_detail_v4'
    || rpcName === 'get_property_qr_metadata_v1'
    || rpcName === 'admin_get_property_revision_details_v2'
    || rpcName === 'owner_get_property_revision_status'
    || rpcName === 'owner_get_property_module_v1'
    || rpcName === 'owner_list_properties_v2'
    || rpcName === 'owner_list_properties_v3') {
    if (request.p_property_id !== propertyId) return false;
    return !revisionId
      || rpcName !== 'admin_get_property_revision_details_v2'
      || request.p_revision_id === revisionId;
  }
  return false;
}
