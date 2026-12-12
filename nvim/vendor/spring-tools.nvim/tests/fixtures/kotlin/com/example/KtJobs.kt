package com.example

import org.springframework.scheduling.annotation.Scheduled

class KtJobs {
    @Scheduled(fixedRate = 5000)
    fun poll() {
    }
}
