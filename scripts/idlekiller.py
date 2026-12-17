#!/usr/bin/env python3
import os
from datetime import datetime

who_result = os.popen("w -hf").read()

for line in who_result.split("\n")[:-1]:
    splitline = line.split()
    username = splitline[0]
    login_time = splitline[2]
    now = datetime.now()
    print(datetime.strptime(login_time, '%I:%M'))
    print(username, login_time, now)
