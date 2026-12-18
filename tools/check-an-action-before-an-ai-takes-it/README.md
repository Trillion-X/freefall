# check-an-action-before-an-ai-takes-it

One actor acts on a computer at a time: an exclusive lock on one file (`do-work/one_actor_at_a_time.py`). The refusal texts are DATA in `read-data/acting-lock.json`. Carried from Freefall src/freefall/safety/acting.py (origin/main 9a81e12). The egress check (which hosts and providers an AI may use) is bound to Freefall's config and stays in Freefall for now.
