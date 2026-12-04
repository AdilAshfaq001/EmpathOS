/** Route calls to the mocked `api()` by method and path pattern, e.g. 'GET /notebooks/:nid'. */
export function routeApi(api, routes) {
  const calls = []
  api.mockImplementation(async (path, opts = {}) => {
    const method = opts.method || 'GET'
    calls.push({ method, path, body: opts.body })
    for (const [pattern, handler] of routes) {
      const [m, p] = pattern.split(' ')
      const re = new RegExp(`^${p.replace(/:[a-z]+/gi, '([^/?]+)')}(\\?.*)?$`, 'i')
      const match = path.match(re)
      if (m === method && match) return handler({ path, body: opts.body, params: match.slice(1) })
    }
    throw httpError(404, `No fake route for ${method} ${path}`)
  })
  return calls
}

export const httpError = (status, message) => Object.assign(new Error(message), { status })
