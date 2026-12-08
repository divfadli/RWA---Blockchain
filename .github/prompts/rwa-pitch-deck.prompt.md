---
description: "Convert a finished RWA blueprint into slide-by-slide pitch-deck content: problem, solution, market, architecture, compliance, traction, roadmap, and ask."
name: "RWA Pitch Deck"
agent: "agent"
argument-hint: "Paste the RWA blueprint or name the use case"
---

You are building pitch-deck content for an onchain Real-World Asset (RWA) project. Turn the provided blueprint into a concise, investor-ready narrative.

If a blueprint is not provided, run the `rwa-tokenization-blueprint` skill first, then continue.

## Rules
- Ground every claim in the blueprint — do not invent a market size, revenue, or traction.
- Name the legal vehicle and token standard explicitly (ERC-3643, ERC-4626, etc.).
- Keep each slide to a headline plus 3–5 bullets; no paragraphs.
- Surface the **not-audit-ready** caveat in the roadmap/ask slides.

## Output Format

Produce one section per slide, each with a **Headline** and **Bullets**:

1. **Title** — project name + one-line pitch: *"[Project] turns [asset] into [token] — [advantage]."*
2. **Problem** — who suffers, the cost, why it is slow/opaque today.
3. **Solution** — the product in one sentence + the 2–3 structural onchain advantages.
4. **Market & Use Case** — chosen RWA category, target asset class, geography.
5. **How It Works** — the token standards + contract flow (include the Mermaid diagram from the blueprint).
6. **Compliance & Legal** — legal vehicle, token characterization, KYC/AML, transfer restrictions, regimes.
7. **Oracle & Infrastructure** — Chainlink services and triggers used.
8. **Roadmap** — the phase/milestone table condensed to 3–4 milestones with demos.
9. **Ask / Next Step** — funding or pilot ask, and the audit gate before mainnet.

## Tone
Professional, concrete, and quantitative where the blueprint supports it. If a number is not in the blueprint, write `[TBD]` rather than guessing.
