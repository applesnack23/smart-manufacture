# ppo_weights.py — 학습한 8 × 8 신경망의 가중치와 12 상태 확률 보기
import json, sys
import numpy as np
from stable_baselines3 import PPO
sys.path.append(".")
from ai_table import STATES, NAME

model = PPO.load("conveyor_rl/ppo_conveyor_8x8", device="cpu")
pi = model.policy

# [1] 가중치 꺼내기 — 층마다 W(길목) 와 b(편향)
net = pi.mlp_extractor.policy_net               # 선형 · tanh · 선형 · tanh
layers = [net[0], net[2], pi.action_net]
out = []
for k, L in enumerate(layers):
    W = L.weight.detach().numpy()
    b = L.bias.detach().numpy()
    print(f"층 {k + 1}: 입력 {W.shape[1]} → 출력 {W.shape[0]}",
          f"가중치 {W.size} 개 + 편향 {b.size} 개")
    out.append({"W": W.round(4).tolist(), "b": b.round(4).tolist()})
with open("conveyor_rl/ppo_weights.json", "w") as f:
    json.dump(out, f, indent=1)

# [2] 12 가지 상태의 행동 확률
for a, b, last in STATES:
    obs, _ = pi.obs_to_tensor(np.array([a, b, last]))
    p = pi.get_distribution(obs).distribution.probs[0]
    p = p.detach().numpy()
    print(f"A,B,LAST = {a},{b},{last}  STOP {p[0]:.2f}",
          f"LEFT {p[1]:.2f}  RIGHT {p[2]:.2f} -> {NAME[int(p.argmax())]}")
print("저장: conveyor_rl/ppo_weights.json")
