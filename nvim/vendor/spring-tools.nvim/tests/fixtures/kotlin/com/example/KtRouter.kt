package com.example

import org.springframework.context.annotation.Bean
import org.springframework.context.annotation.Configuration
import org.springframework.web.reactive.function.server.RouterFunction
import org.springframework.web.reactive.function.server.RouterFunctions
import org.springframework.web.reactive.function.server.ServerResponse

@Configuration
class KtRouter {

    @Bean
    fun routes(): RouterFunction<ServerResponse> =
        RouterFunctions.route(RequestPredicates.GET("/kt/functional"), this::handle)
}
