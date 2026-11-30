#pragma once
int RelinkStart(const char *config, const char *naive, const char *directory);
int RelinkStartSaved(const char *config, const char *naive, const char *directory, const char *host);
int RelinkRestart(const char *config, const char *naive, const char *directory, const char *host);
void RelinkStop(void);
int RelinkDelay(void);
long long RelinkBytes(int sent);
