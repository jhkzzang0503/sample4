export type Post = {
  id: number;
  title: string;
  content: string;
  author: string;
  createdAt: string;
};

export type NewPost = Pick<Post, 'title' | 'content'>;
export type Account = { username: string; role: 'USER' | 'ADMIN' };
export type Login = { username: string; password: string };

export class ApiError extends Error {
  constructor(readonly status: number) {
    super(`요청 실패 (${status})`);
  }
}

async function call<T>(path: string, init?: RequestInit): Promise<T> {
  const headers = new Headers(init?.headers);
  if (init?.body) headers.set('Content-Type', 'application/json');
  if (init?.method) headers.set('X-Board-Request', '1');
  const res = await fetch(path, { ...init, headers });
  if (!res.ok) throw new ApiError(res.status);
  return res.status === 204 ? (undefined as T) : res.json();
}

export const getAccount = () => call<Account>('/api/auth/me');
export const login = (credentials: Login) => call<Account>('/api/auth/login', {
  method: 'POST',
  body: JSON.stringify(credentials),
});
export const logout = () => call<void>('/api/auth/logout', { method: 'POST' });

export const listPosts = () => call<Post[]>('/api/posts');
export const createPost = (p: NewPost) => call<Post>('/api/posts', { method: 'POST', body: JSON.stringify(p) });
export const deletePost = (id: number) => call<void>(`/api/posts/${id}`, { method: 'DELETE' });
