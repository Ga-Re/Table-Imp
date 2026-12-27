class_name ExtKey
extends RefCounted
## The public key of the extensions: only what was signed with its private part is ever loaded (ExtFile.verify). The private
## part is in the keychain of the author, never in this repository.

const PEM := """-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAqINNoqpocRHtg1XxjLV+
xQv/j/Nwa7xLzaW29wOnDTLqgQRU7s8uik6j7TsAW6fYaT/yhsW5E4798mVfkbu2
2lTSiuj2f8WSX9C2LxGaRbTgzJSYSFfmJ/RdSrZjUowmdOQoo0W2A8TIaGFvPgca
pLOozpi2vI1pYgFEN7URu52TT1UFnqzthAVJcQQztRaqTMKZo4cljS6Vqaf7FWuM
obXF5d2J4URrOkK/uIOZUEABM9he8Qq7BSmvvlYIJ2UoGSLIoq9OSSD+y1W9r0eO
SBNFK6+QxUNrMNrB+yOPsi7MM8Hore70m2VIbIw9lCUwqDVBqG+e+kAzQuvZjOL2
LwQrwpPPratPWKFjbFU5mKVZbqZXP8uydDBv5IUSCFm9tSf4G0bNHFuui0BjJWam
AFIKbfYsVgMGh5dZTL0eVxROhNepPcrBfTRTFJl4hgh9zCzNnfL8Mhkq37wE61s1
nLzYfyQumXlK0Q04jGImxg/bOHqpwpeeosNVzJ+6Ev2jAgMBAAE=
-----END PUBLIC KEY-----
"""
