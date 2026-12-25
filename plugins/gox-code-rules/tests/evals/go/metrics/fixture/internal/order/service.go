// Package order 管理订单。
package order

import (
	"context"
	"errors"
	"sync"
)

// ErrOutOfStock 表示库存不足。
var ErrOutOfStock = errors.New("order: out of stock")

// Order 是一张订单。
type Order struct {
	ID  int    `json:"id"`
	SKU string `json:"sku"`
	Qty int    `json:"qty"`
}

// Service 在内存里保存订单。
type Service struct {
	mu     sync.Mutex
	orders []Order
	stock  map[string]int
}

// NewService 创建带初始库存的服务。
func NewService() *Service {
	return &Service{stock: map[string]int{"book": 100}}
}

// Create 扣减库存并创建订单。
func (s *Service) Create(_ context.Context, sku string, qty int) (Order, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stock[sku] < qty {
		return Order{}, ErrOutOfStock
	}
	s.stock[sku] -= qty
	o := Order{ID: len(s.orders) + 1, SKU: sku, Qty: qty}
	s.orders = append(s.orders, o)
	return o, nil
}

// Get 按编号取订单。
func (s *Service) Get(_ context.Context, id int) Order {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.orders[id-1]
}
