import { FormEvent, useEffect, useState } from 'react';
import { Account, ApiError, createPost, deletePost, getAccount, listPosts, login, logout, Post } from './api';
import { formatDate } from './formatDate';

const emptyPost = { title: '', content: '' };

export default function App() {
  const [posts, setPosts] = useState<Post[]>([]);
  const [open, setOpen] = useState<number | null>(null);
  const [error, setError] = useState('');
  const [form, setForm] = useState(emptyPost);
  const [account, setAccount] = useState<Account | null>(null);
  const [credentials, setCredentials] = useState({ username: '', password: '' });
  const [checkingSession, setCheckingSession] = useState(true);
  const [authBusy, setAuthBusy] = useState(false);

  const load = () => listPosts().then(setPosts).catch((err: Error) => setError(err.message));
  useEffect(() => {
    load();
    getAccount().then(setAccount).catch((err: Error) => {
      if (!(err instanceof ApiError && err.status === 401)) setError(err.message);
    }).finally(() => setCheckingSession(false));
  }, []);

  const signIn = async (event: FormEvent) => {
    event.preventDefault();
    setError('');
    setAuthBusy(true);
    try {
      setAccount(await login(credentials));
    } catch (err) {
      setError(err instanceof ApiError && err.status === 401
        ? '로그인 정보가 올바르지 않습니다.'
        : (err as Error).message);
    } finally {
      setCredentials((current) => ({ ...current, password: '' }));
      setAuthBusy(false);
    }
  };

  const signOut = async () => {
    setError('');
    setAuthBusy(true);
    try {
      await logout();
      setAccount(null);
      setForm(emptyPost);
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setAuthBusy(false);
    }
  };

  const showWriteError = (err: unknown) => {
    if (err instanceof ApiError && err.status === 401) {
      setAccount(null);
      setError('다시 로그인해 주세요.');
      return;
    }
    setError((err as Error).message);
  };

  const submit = async (event: FormEvent) => {
    event.preventDefault();
    setError('');
    try {
      await createPost(form);
      setForm(emptyPost);
      await load();
    } catch (err) {
      showWriteError(err);
    }
  };

  const remove = async (id: number) => {
    setError('');
    try {
      await deletePost(id);
      await load();
    } catch (err) {
      showWriteError(err);
    }
  };

  return (
    <main>
      <h1>게시판</h1>

      {checkingSession ? <p>로그인 상태 확인 중</p> : account ? (
        <div className="row card">
          <span>{account.username} · {account.role === 'ADMIN' ? '관리자' : '일반 사용자'}</span>
          <button type="button" onClick={signOut} disabled={authBusy}>로그아웃</button>
        </div>
      ) : (
        <form onSubmit={signIn} className="card">
          <input
            aria-label="사용자 ID" placeholder="사용자 ID" autoComplete="username" required maxLength={32}
            value={credentials.username}
            onChange={(event) => setCredentials({ ...credentials, username: event.target.value })}
          />
          <input
            aria-label="비밀번호" placeholder="비밀번호" type="password" autoComplete="current-password" required
            maxLength={256} value={credentials.password}
            onChange={(event) => setCredentials({ ...credentials, password: event.target.value })}
          />
          <button type="submit" disabled={authBusy}>로그인</button>
        </form>
      )}

      {account && (
        <form onSubmit={submit} className="card">
          <input
            aria-label="제목" placeholder="제목" required maxLength={255} value={form.title}
            onChange={(event) => setForm({ ...form, title: event.target.value })}
          />
          <textarea
            aria-label="내용" placeholder="내용" rows={3} required maxLength={4000} value={form.content}
            onChange={(event) => setForm({ ...form, content: event.target.value })}
          />
          <button type="submit">글쓰기</button>
        </form>
      )}

      {error && <p className="error" role="alert">{error}</p>}

      <ul className="list">
        {posts.map((p) => (
          <li key={p.id} className="card">
            <button className="title" onClick={() => setOpen(open === p.id ? null : p.id)}>{p.title}</button>
            <span className="meta" title={formatDate(p.createdAt).full}>{p.author} · {formatDate(p.createdAt).short}</span>
            {open === p.id && (
              <div className="body">
                <p>{p.content}</p>
                {account && (account.role === 'ADMIN' || account.username === p.author) && (
                  <button className="ghost" onClick={() => remove(p.id)}>삭제</button>
                )}
              </div>
            )}
          </li>
        ))}
      </ul>
    </main>
  );
}
