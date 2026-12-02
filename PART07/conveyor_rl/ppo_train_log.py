# ppo_train_log.py — ppo_train.py + 학습 기록 남기기 (train_logger.py)
#   기록 폴더: conveyor_rl/trainlog_날짜_시각/
from stable_baselines3 import PPO
from conveyor_env import ConveyorEnv
from train_logger import TrainLogger

env = ConveyorEnv()                               # [1] 환경
net = dict(pi=[8, 8], vf=[8, 8])                  # 층 2 개 · 뉴런 8 개씩
model = PPO("MlpPolicy", env,                     # [2] 에이전트
            policy_kwargs=dict(net_arch=net),
            n_steps=256, batch_size=64, gamma=0.99,
            learning_rate=0.0003, verbose=1,
            tensorboard_log="conveyor_rl/logs")
model.learn(total_timesteps=20000,                # [3] 연습 + 기록
            callback=TrainLogger())
model.save("conveyor_rl/ppo_conveyor_8x8")        # [4] 저장 (.zip)
env.close()
