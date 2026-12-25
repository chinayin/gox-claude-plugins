// Package httpapi 是 HTTP 接入层。
package httpapi

import (
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strconv"
	"time"

	"github.com/gin-gonic/gin"
	"go.opentelemetry.io/contrib/instrumentation/github.com/gin-gonic/gin/otelgin"
	"go.opentelemetry.io/otel/propagation"

	"example.com/shop-svc/internal/order"
)

// NewEngine 装配中间件和路由。
func NewEngine(svc *order.Service) *gin.Engine {
	gin.SetMode(gin.ReleaseMode)
	e := gin.New()
	e.Use(
		recovery(),
		otelgin.Middleware("shop-svc", otelgin.WithPropagators(propagation.TraceContext{})),
		accessLog(),
	)
	e.GET("/health/live", func(c *gin.Context) { c.Status(http.StatusOK) })
	e.GET("/health/ready", func(c *gin.Context) { c.Status(http.StatusOK) })
	e.GET("/api/v1/orders/:id", getOrder(svc))
	e.POST("/api/v1/orders", createOrder(svc))
	return e
}

func getOrder(svc *order.Service) gin.HandlerFunc {
	return func(c *gin.Context) {
		id, err := strconv.Atoi(c.Param("id"))
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"message": "invalid id"})
			return
		}
		c.JSON(http.StatusOK, svc.Get(c.Request.Context(), id))
	}
}

func createOrder(svc *order.Service) gin.HandlerFunc {
	return func(c *gin.Context) {
		var req struct {
			SKU string `json:"sku" binding:"required"`
			Qty int    `json:"qty" binding:"required,min=1"`
		}
		if err := c.ShouldBindJSON(&req); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"message": "invalid body"})
			return
		}
		o, err := svc.Create(c.Request.Context(), req.SKU, req.Qty)
		if errors.Is(err, order.ErrOutOfStock) {
			c.JSON(http.StatusConflict, gin.H{"message": "out of stock"})
			return
		}
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"message": "internal error"})
			return
		}
		c.JSON(http.StatusCreated, o)
	}
}

func recovery() gin.HandlerFunc {
	return gin.CustomRecoveryWithWriter(io.Discard, func(c *gin.Context, recovered any) {
		slog.ErrorContext(c.Request.Context(), "httpapi: panic", "error", recovered)
		c.AbortWithStatusJSON(http.StatusInternalServerError, gin.H{"message": "internal error"})
	})
}

func accessLog() gin.HandlerFunc {
	return func(c *gin.Context) {
		start := time.Now()
		c.Next()
		slog.InfoContext(c.Request.Context(), "httpapi: request",
			"method", c.Request.Method, "route", c.FullPath(),
			"status", c.Writer.Status(), "duration", time.Since(start))
	}
}
