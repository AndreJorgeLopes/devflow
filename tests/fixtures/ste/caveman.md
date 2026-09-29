Bug in auth middleware. Token expiry check use `<` not `<=`. Fix: swap operator.
Inline obj prop → new ref → re-render. Wrap in `useMemo`.
Pool reuse DB conn. Skip handshake → fast under load.
