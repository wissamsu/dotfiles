package com.example;

import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.kafka.annotation.KafkaListener;
import org.springframework.context.event.EventListener;

public class Jobs {
    @Scheduled(cron = "0 0 * * * *")
    public void nightly() {}

    @KafkaListener(topics = "users")
    public void onUser(String msg) {}

    @EventListener
    public void onEvent(Object e) {}
}
