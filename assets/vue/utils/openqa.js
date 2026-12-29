export function getOpenQAParams(params) {
  const searchParams = new URLSearchParams();
  for (const [key, value] of Object.entries(params)) {
    if (Array.isArray(value)) {
      value.forEach(item => searchParams.append(key, item));
    } else if (value !== undefined) {
      searchParams.append(key, value);
    }
  }
  return searchParams;
}

export function getOpenQALink(baseUrl, baseParams, status) {
  const searchParams = getOpenQAParams(baseParams);
  if (status === 'passed') searchParams.append('result', 'ok');
  else if (status === 'failed') searchParams.append('result', 'not_ok');
  else if (status === 'waiting') searchParams.append('result', 'none');
  return `${baseUrl}?${searchParams.toString()}`;
}
